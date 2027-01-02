import Foundation
import Testing
@testable import EmbrCore

@Suite("SessionHandover")
struct SessionHandoverTests {
    private static let zero = 1_798_845_600.0

    /// A session's playlist as the rewriter leaves it: pieces of two seconds of one broadcast, whose piece `n` was filmed
    /// at `zero + 2n`, listed under `n - offset`.
    private func playlist(_ pieces: ClosedRange<Int>, session: String, offset: Int = 0, map: Bool = false) -> String {
        var lines = ["#EXTM3U", "#EXT-X-VERSION:6", "#EXT-X-TARGETDURATION:2", "#EXT-X-MEDIA-SEQUENCE:\(pieces.lowerBound - offset)"]
        if map { lines.append("#EXT-X-MAP:URI=\"https://edge/\(session)/init.mp4\"") }
        for piece in pieces {
            lines.append("#EXT-X-PROGRAM-DATE-TIME:" + LivePlaylistRewriter.format(Date(timeIntervalSince1970: Self.zero + Double(piece) * 2)))
            lines.append("#EXTINF:2.000,live")
            lines.append("https://edge/\(session)/\(piece).ts")
        }
        return lines.joined(separator: "\n")
    }

    private func read(_ text: String?) -> [Int: String] {
        guard let text, let playlist = DatedPlaylist(text, url: URL(string: "https://edge/")!) else { return [:] }
        return Dictionary(uniqueKeysWithValues: playlist.segments.map { ($0.sequence, $0.url.path) })
    }

    @Test("A piece the player has keeps its address, and later ones come from the new session")
    func keepsWhatWasGiven() {
        var handover = SessionHandover()
        handover.note(playlist(100...113, session: "old"))
        let joined = read(handover.join(playlist(101...115, session: "new")))
        #expect(joined[101] == "/old/101.ts" && joined[113] == "/old/113.ts")
        #expect(joined[114] == "/new/114.ts" && joined[115] == "/new/115.ts")
        #expect(handover.shift == 0)
    }

    @Test("No number ever changes its address or its moment over three sessions, whatever they number from")
    func invariantOverSessions() throws {
        var handover = SessionHandover(), seen: [Int: (String, Double)] = [:], newest = 0
        func check(_ text: String) throws {
            let playlist = try #require(DatedPlaylist(text, url: URL(string: "https://edge/")!))
            for segment in playlist.segments {
                if let known = seen[segment.sequence] { #expect(known == (segment.url.path, segment.start)) }
                seen[segment.sequence] = (segment.url.path, segment.start)
            }
            #expect(playlist.segments.last!.sequence >= newest)
            newest = playlist.segments.last!.sequence
        }
        for head in 100..<140 {
            let text = playlist(head - 13...head, session: "a")
            handover.note(text)
            try check(text)
        }
        for (session, heads, offset) in [("b", 140..<190, 83), ("c", 190..<260, -4000)] {
            let first = handover.join(playlist(heads.lowerBound - 13...heads.lowerBound, session: session, offset: offset))
            try check(#require(first))
            for head in heads.dropFirst() {
                try check(handover.follow(playlist(head - 13...head, session: session, offset: offset)))
            }
        }
        #expect(seen[259]?.0 == "/c/259.ts" && seen[140]?.0 == "/b/140.ts")
    }

    @Test("A session still in its ad, or listing too little yet, is not joined")
    func waitsForTheNewSession() {
        var handover = SessionHandover()
        handover.note(playlist(100...113, session: "old"))
        let ad = playlist(0...13, session: "new").replacingOccurrences(of: ",live", with: ",Amazon|123")
        #expect(handover.join(ad) == nil)
        #expect(handover.join(playlist(110...114, session: "new", offset: 93)) == nil)
        #expect(handover.join(playlist(90...111, session: "new")) == nil, "it is behind what the player already has")
        #expect(handover.join(playlist(300...313, session: "new")) == nil, "they share no piece")
        #expect(handover.shift == 0)
        #expect(read(handover.join(playlist(106...114, session: "new", offset: 93)))[114] == "/new/114.ts")
        #expect(handover.shift == 93)
    }

    @Test("A broadcast in long pieces lists few of them, and its next session is joined all the same")
    func longPieces() {
        func long(_ pieces: ClosedRange<Int>, session: String) -> String {
            playlist(pieces, session: session).replacingOccurrences(of: "#EXTINF:2.000", with: "#EXTINF:4.167")
        }
        var handover = SessionHandover()
        handover.note(long(100...106, session: "old"))
        #expect(handover.join(long(104...107, session: "new")) == nil)
        #expect(read(handover.join(long(101...107, session: "new")))[107] == "/new/107.ts")
    }

    @Test("Each piece of fragmented video keeps the initialization segment of its own session")
    func mapsFollowTheirPieces() throws {
        var handover = SessionHandover()
        handover.note(playlist(100...113, session: "old", map: true))
        let joined = handover.join(playlist(101...115, session: "new", map: true))
        let text = try #require(joined)
        let segments = try #require(DatedPlaylist(text, url: URL(string: "https://edge/")!)).segments
        #expect(segments.allSatisfy { $0.initialization?.path == ($0.sequence < 114 ? "/old/init.mp4" : "/new/init.mp4") })
        #expect(text.components(separatedBy: "#EXT-X-MAP:").count == 3)
    }

    @Test("A quality the player has not had yet, or left minutes ago, goes over by the numbers of the one it plays")
    func siblings() {
        var new = SessionHandover(), old = SessionHandover()
        old.note(playlist(100...113, session: "old"))
        #expect(!new.hasBegun && old.hasBegun)
        new.move(by: 50)
        old.move(by: 50)
        let reload = playlist(200...213, session: "new", offset: 50)
        #expect(read(new.follow(reload)) == read(old.follow(reload)))
        #expect(read(new.follow(reload))[213] == "/new/213.ts")
    }

    @Test("The session read now goes on by its numbers while the one after it is looked for")
    func goesOnWhileTheNextIsLookedFor() {
        var handover = SessionHandover()
        handover.note(playlist(100...113, session: "a"))
        #expect(handover.join(playlist(101...114, session: "b", offset: 90)) != nil)
        #expect(handover.join(playlist(90...111, session: "c", offset: -7)) == nil)
        #expect(read(handover.follow(playlist(102...115, session: "b", offset: 90)))[115] == "/b/115.ts")
        #expect(read(handover.join(playlist(103...116, session: "c", offset: -7)))[116] == "/c/116.ts")
        #expect(handover.shift == -7)
    }

    @Test("The ad a session began with is never told to the player, one that comes later is")
    func adsThatPassedUnseen() throws {
        func telling(_ id: String, _ text: String) -> String {
            text.replacingOccurrences(of: "#EXT-X-VERSION:6", with: "#EXT-X-VERSION:6\n#EXT-X-DATERANGE:ID=\"stitched-ad-\(id)\",CLASS=\"twitch-stitched-ad\",DURATION=30")
        }
        var handover = SessionHandover()
        handover.note(playlist(100...113, session: "old"))
        let joined = handover.join(telling("1", playlist(104...114, session: "new", offset: 90)))
        #expect(try !#require(joined).contains("stitched-ad"))
        #expect(!handover.follow(telling("1", playlist(105...115, session: "new", offset: 90))).contains("stitched-ad"))
        #expect(handover.follow(telling("2", playlist(106...116, session: "new", offset: 90))).contains("stitched-ad-2"))
    }

    @Test("A joined playlist loses nothing the player does not need: header, tags and the rest stay")
    func keepsEverythingElse() throws {
        var handover = SessionHandover()
        let next = playlist(100...113, session: "old") + "\n#EXT-X-TWITCH-PREFETCH:https://edge/old/p.ts"
        handover.note(next)
        #expect(handover.join(next) == next)
    }
}
