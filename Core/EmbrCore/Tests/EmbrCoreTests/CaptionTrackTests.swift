import Foundation
import Testing
@testable import EmbrCore

/// The subtitles a player draws by itself in picture in picture, as the playlist it reads them from.
@Suite("Captions for picture in picture")
struct CaptionTrackTests {
    private static let tie = CaptionTrack.Tie(moment: 1_797_960_000, stamp: 100)

    /// The pieces of a playlist, decoded, by the number of the second they stand for.
    private static func pieces(of playlist: String) -> [(second: Int, text: String)] {
        let lines = playlist.components(separatedBy: "\n")
        let first = lines.first { $0.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") }.flatMap { Int($0.dropFirst(22)) } ?? -1
        return lines.filter { $0.hasPrefix("data:text/vtt;base64,") }.enumerated().map { index, line in
            (first + index, Data(base64Encoded: String(line.dropFirst(21))).map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
    }

    @Test("The playlist lists every whole second that is settled, dated and one second long, from half a minute before the picture")
    func lists() {
        var track = CaptionTrack(around: 1_797_960_040.4, at: 0)
        track.write("Hello", until: 1_797_960_013.7)
        let playlist = track.playlist(tiedTo: Self.tie)
        #expect(playlist.hasPrefix("#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:1797960010\n#EXT-X-PROGRAM-DATE-TIME:"))
        #expect(Self.pieces(of: playlist).map(\.second) == [1_797_960_010, 1_797_960_011, 1_797_960_012])
        #expect(playlist.components(separatedBy: "#EXTINF:1.000,").count == 4)
        #expect(!playlist.contains("ENDLIST"))
    }

    @Test("The first playlist reaches back as far as Twitch's own, since a short one holds the picture up")
    func reachesBack() {
        var track = CaptionTrack(around: 1000, at: 0)
        track.write("", until: track.goal(for: 1000, isMoving: true, at: 0))
        let seconds = Self.pieces(of: track.playlist(tiedTo: Self.tie)).map(\.second)
        #expect(seconds.first == 973 && seconds.last == 1002)
    }

    @Test("A piece ties the start of its second to the video's own stamp")
    func ties() {
        var track = CaptionTrack(around: 1_797_960_040, at: 0)
        track.write("Hello", until: 1_797_960_012)
        #expect(track.piece(1_797_960_010, tiedTo: Self.tie) == """
        WEBVTT
        X-TIMESTAMP-MAP=MPEGTS:9900000,LOCAL:00:00:00.000

        00:00.000 --> 00:01.000
        Hello

        """)
    }

    @Test("Stamps wrap at 33 bits, before and after the piece they were read from")
    func wraps() {
        var track = CaptionTrack(around: 1030, at: 0)
        track.write("Hello", until: 1002)
        let last = Double(0x1_FFFF_FFFF) / 90_000
        #expect(track.piece(1001, tiedTo: .init(moment: 1000, stamp: last)).contains("MPEGTS:89999,"))
        #expect(track.piece(1000, tiedTo: .init(moment: 1001, stamp: 0.5)).contains("MPEGTS:\(0x1_FFFF_FFFF + 1 - 45000),"))
    }

    @Test("Words that change inside a second are cut there, and silence writes no cue")
    func changes() {
        var track = CaptionTrack(around: 1030, at: 0)
        track.write("", until: 1000.5)
        track.write("One\ntwo", until: 1001.25)
        track.write("Three", until: 1003)
        #expect(Self.cues(track.piece(1000, tiedTo: Self.tie)) == ["00:00.500 --> 00:01.000|One|two"])
        #expect(Self.cues(track.piece(1001, tiedTo: Self.tie)) == ["00:00.000 --> 00:00.250|One|two", "00:00.250 --> 00:01.000|Three"])
        #expect(Self.cues(track.piece(1002, tiedTo: Self.tie)) == ["00:00.000 --> 00:01.000|Three"])
    }

    private static func cues(_ piece: String) -> [String] {
        piece.components(separatedBy: "\n\n").dropFirst().map { $0.trimmingCharacters(in: .newlines).replacingOccurrences(of: "\n", with: "|") }
    }

    @Test("Writing in tenths of a second gives the same track as writing at once")
    func smallSteps() {
        var quick = CaptionTrack(around: 1030, at: 0), slow = quick
        quick.write("One", until: 1004)
        quick.write("", until: 1006)
        for tenth in 1 ... 60 { slow.write(tenth <= 40 ? "One" : "", until: 1000 + Double(tenth) / 10) }
        let atOnce = quick.playlist(tiedTo: Self.tie)
        #expect(slow.playlist(tiedTo: Self.tie) == atOnce)
    }

    @Test("WebVTT's own signs are spelled out and an empty row does not end the cue")
    func escapes() {
        var track = CaptionTrack(around: 1030, at: 0)
        track.write("<3 & a --> b\n\nsecond", until: 1001)
        #expect(Self.cues(track.piece(1000, tiedTo: Self.tie, onTop: true)) == ["00:00.000 --> 00:01.000 line:0|&lt;3 &amp; a --&gt; b|second"])
    }

    @Test("Only the newest seconds stay, and what still stands in them stays with them")
    func bounded() {
        var track = CaptionTrack(around: 1030, at: 0)
        for second in 1 ... 500 { track.write(second.isMultiple(of: 2) ? "Line \(second)" : "", until: 1000 + Double(second)) }
        _ = track.goal(for: 1537, isMoving: true, at: 0)
        track.write("Long", until: 1540)
        let pieces = Self.pieces(of: track.playlist(tiedTo: Self.tie))
        #expect(pieces.count == CaptionTrack.listed)
        #expect(pieces.last?.second == 1539)
        #expect(pieces.last?.text.contains("Long") == true)
        #expect(pieces.allSatisfy { Self.cues($0.text).count <= 1 })
    }

    /// Plays a track as a player does: a picture that moves at `rate`, stands or cannot be told, for `seconds`, in tenths.
    private static func play(_ track: inout CaptionTrack, from picture: Double?, rate: Double, at now: Double, for seconds: Int) -> [Int] {
        var lengths: [Int] = []
        for tenth in 1 ... seconds * 10 {
            let passed = Double(tenth) / 10
            track.write("", until: track.goal(for: picture.map { $0 + passed * rate }, isMoving: rate > 0, at: now + passed))
            if tenth.isMultiple(of: 10) { lengths.append(Self.pieces(of: track.playlist(tiedTo: Self.tie)).last?.second ?? 0) }
        }
        return lengths
    }

    @Test("It is written three seconds ahead of a picture that moves, and never backwards")
    func leads() {
        var track = CaptionTrack(around: 1000, at: 0)
        track.write("", until: track.goal(for: 1000, isMoving: true, at: 0))
        #expect(track.written == 1003)
        _ = Self.play(&track, from: 1000, rate: 1, at: 0, for: 20)
        #expect(abs(track.written - 1023) < 0.01)
        track.write("", until: track.goal(for: 1015, isMoving: true, at: 20))
        #expect(abs(track.written - 1023) < 0.01)
    }

    @Test("The first list ends two seconds before what the player has loaded, and never nearer to the picture than the lead", arguments: [0, 3.9, 5.5, 8.1, 11.7])
    func reaches(loaded: Double) {
        var track = CaptionTrack(around: 1000.4, loaded: loaded, at: 0)
        track.write("", until: track.goal(for: 1000.4, isMoving: true, at: 0))
        #expect(abs(track.written - (1000.4 + max(3, loaded - 2))) < 0.01)
        let end = Self.pieces(of: track.playlist(tiedTo: Self.tie)).last.map { Double($0.second + 1) } ?? 0
        #expect(1000.4 + loaded - end < 3)
    }

    @Test("A track that began far ahead of the picture comes back to its lead, and the list grows every other second meanwhile")
    func comesBack() {
        var track = CaptionTrack(around: 1000, loaded: 10, at: 0)
        track.write("", until: track.goal(for: 1000, isMoving: true, at: 0))
        #expect(track.written == 1008)
        let ends = Self.play(&track, from: 1000, rate: 1, at: 0, for: 12)
        #expect(zip(ends, ends.dropFirst(2)).allSatisfy { $1 > $0 })
        #expect(track.written >= 1015 && track.written - 1012 < 3.6)
    }

    @Test("It reaches as far when the page is late with its first words")
    func reachesAlone() {
        var track = CaptionTrack(around: 1000, loaded: 9, at: 0)
        track.keepUp(at: 1.2)
        #expect(track.written == 1007)
    }

    @Test("The list grows every second while the picture stands or its time cannot be told", arguments: [1000.0, nil])
    func neverStandsStill(picture: Double?) {
        var track = CaptionTrack(around: 1000, at: 0)
        track.write("", until: track.goal(for: 1000, isMoving: true, at: 0))
        let ends = Self.play(&track, from: picture, rate: 0, at: 0, for: 90)
        #expect(zip(ends, ends.dropFirst(2)).allSatisfy { $1 > $0 })
        #expect(abs((ends.last ?? 0) - (ends.first ?? 0) - 89) <= 1)
        let first = Self.pieces(of: track.playlist(tiedTo: Self.tie)).first?.second
        #expect(first ?? 0 <= 998)
    }

    @Test("A picture that went on after a pause catches up while the list grows at half its pace, never slower than every other second")
    func catchesUp() {
        var track = CaptionTrack(around: 1000, at: 0)
        track.write("", until: track.goal(for: 1000, isMoving: true, at: 0))
        _ = Self.play(&track, from: 1000, rate: 0, at: 0, for: 30)
        #expect(abs(track.written - 1033) < 0.01)
        let ends = Self.play(&track, from: 1000, rate: 1, at: 30, for: 70)
        #expect(zip(ends, ends.dropFirst(2)).allSatisfy { $1 > $0 })
        #expect(track.written - 1070 < 3.6)
    }

    @Test("A pause of an hour keeps two minutes")
    func longPause() {
        var track = CaptionTrack(around: 1000, at: 0)
        track.write("", until: track.goal(for: 1000, isMoving: false, at: 3600))
        #expect(track.written > 4500)
        let pieces = Self.pieces(of: track.playlist(tiedTo: Self.tie))
        #expect(pieces.count == CaptionTrack.kept)
    }

    @Test("It goes on by itself without words once the page has been silent for a second")
    func keepsUp() {
        var track = CaptionTrack(around: 1000, at: 0)
        track.write("One", until: track.goal(for: 1000, isMoving: true, at: 0))
        track.keepUp(at: 0.9)
        #expect(track.written == 1003)
        track.keepUp(at: 2.5)
        #expect(track.written == 1005.5)
        #expect(Self.cues(track.piece(1004, tiedTo: Self.tie)).isEmpty)
        track.write("Two", until: track.goal(for: 1002.6, isMoving: true, at: 2.6))
        #expect(track.written >= 1005.55)
    }

    @Test("Every moment since it began is its own, and none before")
    func covers() {
        let track = CaptionTrack(around: 1000, at: 0)
        #expect(track.covers(1000) && track.covers(970) && track.covers(5000))
        #expect(!track.covers(969))
    }

    @Test("A track nothing was written on is an empty playlist")
    func empty() {
        var track = CaptionTrack(around: 1030.9, at: 0)
        let playlist = track.playlist(tiedTo: Self.tie)
        #expect(Self.pieces(of: playlist).isEmpty)
        #expect(playlist.contains("#EXT-X-MEDIA-SEQUENCE:1000\n"))
    }

    @Test("A piece stays as it was given first, whatever the tie, the look and the place are by then")
    func givenOnce() {
        var track = CaptionTrack(around: 1000, at: 0)
        track.write("One", until: 1003)
        let before = Self.pieces(of: track.playlist(tiedTo: Self.tie, dress: .init(size: 1)))
        track.write("Two", until: 1008)
        let other = CaptionTrack.Tie(moment: 1000, stamp: 77)
        let after = Self.pieces(of: track.playlist(tiedTo: other, onTop: true, dress: .init(size: 2)))
        let known = Dictionary(uniqueKeysWithValues: before.map { ($0.second, $0.text) })
        #expect(after.filter { known[$0.second] != nil }.count == 25)
        #expect(after.allSatisfy { known[$0.second] == nil || known[$0.second] == $0.text })
        #expect(after.last?.text == track.piece(1007, tiedTo: other, onTop: true, dress: .init(size: 2)))
    }

    @Test("The list never begins earlier than it did, though the picture goes back")
    func neverBackwards() {
        var track = CaptionTrack(around: 1000, at: 0)
        _ = Self.play(&track, from: 1000, rate: 1, at: 0, for: 60)
        let first = Self.pieces(of: track.playlist(tiedTo: Self.tie)).first?.second
        track.write("", until: track.goal(for: 1020, isMoving: true, at: 66))
        let later = Self.pieces(of: track.playlist(tiedTo: Self.tie))
        #expect(first == later.first?.second && later.count > CaptionTrack.listed)
    }

    @Test("Two ties agree while the encoder's clock runs on, also past its end, and not once it began anew")
    func agreeing() {
        let span = Double(0x1_FFFF_FFFF + 1) / 90_000
        #expect(Self.tie.agrees(with: .init(moment: Self.tie.moment + 30, stamp: 130.05)))
        #expect(Self.tie.agrees(with: .init(moment: Self.tie.moment + span, stamp: 100)))
        #expect(CaptionTrack.Tie(moment: 1000, stamp: span - 1).agrees(with: .init(moment: 1010, stamp: 9)))
        #expect(!Self.tie.agrees(with: .init(moment: Self.tie.moment + 30, stamp: 1.4)))
        #expect(!Self.tie.agrees(with: .init(moment: Self.tie.moment + 30, stamp: 130.4)))
    }

    @Test("A look is worn as far as WebVTT goes: size, color, what is behind and a typeface that has a name")
    func dress() {
        var track = CaptionTrack(around: 1030, at: 0)
        track.write("Hello", until: 1001)
        let plain = track.piece(1000, tiedTo: Self.tie, dress: .init(size: 1.8))
        #expect(plain.contains("\nSTYLE\n::cue {\nfont-size: 180%;\n}\n\n00:00.000 --> "))
        let comic = CaptionTrack.Dress(SubtitleLook.template(id: "comic") ?? .standard, size: 1)
        #expect(comic.rules == ["font-size: 100%", "color: #000000", "background-color: #FFFFFF", "font-family: Arial Rounded MT Bold"])
        let film = CaptionTrack.Dress(SubtitleLook.template(id: "film") ?? .standard, size: 1)
        #expect(film.rules == ["font-size: 100%", "color: #FFE36E", "background-color: #000000"])
        let dark = CaptionTrack.Dress(SubtitleLook(text: .init(0x202020), backing: .none, edge: .outline), size: 1)
        #expect(dark.rules.contains("background-color: #FFFFFF"))
    }

    @Test("Every look can be read in picture in picture")
    func readable() {
        for look in SubtitleLook.templates {
            let colors = CaptionTrack.Dress(look, size: 1).rules.compactMap { $0.split(separator: "#").last.flatMap { UInt32($0, radix: 16) } }.map(ChatStyle.Ink.init)
            #expect(colors.count == 2 && colors[0].contrast(with: colors[1]) >= SubtitleLook.contrast, "\(look.template ?? "")")
        }
    }

    private static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/Sound/\(name)", withExtension: nil)))
    }

    @Test("The stamp of a transport stream is its first presentation time, found as soon as its packet is there")
    func transportStreamStamp() throws {
        let piece = try Self.fixture("tone.ts")
        #expect(MediaStamp.start(of: piece, initialization: nil) == 1.4)
        #expect(MediaStamp.start(of: piece.prefix(4 * 188), initialization: nil) == 1.4)
        #expect(MediaStamp.start(of: piece.prefix(100), initialization: nil) == nil)
        #expect(MediaStamp.start(of: Data([0x00, 0x12]) + piece, initialization: nil) == 1.4)
    }

    @Test("The stamp of fragmented MP4 is its first decode time in its own track's scale")
    func fragmentStamp() throws {
        let piece = try Self.fixture("tone.m4s"), initialization = try Self.fixture("tone-init.mp4")
        #expect(MediaStamp.start(of: piece, initialization: initialization) == 0)
        var moved = [UInt8](piece)
        let place = try #require(Self.place(of: "tfdt", in: moved))
        let isLong = moved[place + 4] == 1
        for (index, byte) in (isLong ? [0, 0, 0, 0, 0, 0x2D, 0xC6, 0xC0] : [0, 0x2D, 0xC6, 0xC0] as [UInt8]).enumerated() { moved[place + 8 + index] = byte }
        #expect(MediaStamp.start(of: Data(moved), initialization: initialization) == 62.5)
        #expect(MediaStamp.start(of: piece.prefix(30), initialization: initialization) == nil)
        #expect(MediaStamp.start(of: piece, initialization: Data()) == nil)
    }

    private static func place(of box: String, in bytes: [UInt8]) -> Int? {
        let name = Array(box.utf8)
        return bytes.indices.dropLast(4).first { Array(bytes[$0 ..< $0 + 4]) == name }
    }
}
