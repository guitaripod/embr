import Foundation
import Testing
@testable import EmbrCore

private let twitch = URL(string: "https://video.example/live/480p/index-dvr.m3u8?sig=abc")!

/// A live stream as Twitch lists it to one viewer: pieces of two seconds, the last fourteen of them in the playlist, ads
/// where the stream had them, in one or more qualities.
private struct FakeStream {
    var start = 1_797_937_000.0
    var ads: [ClosedRange<Double>] = []
    var isFragmented = false
    /// How much later than before Twitch dates the pieces now, as it does some time after an ad.
    var shift = 0.0

    func list(at now: Double, quality: String = "480p") -> DatedPlaylist {
        let last = Int(((now - start - 3) / 2).rounded(.down))
        var lines = ["#EXTM3U", "#EXT-X-VERSION:6", "#EXT-X-TARGETDURATION:6", "#EXT-X-MEDIA-SEQUENCE:\(max(0, last - 13))"]
        if isFragmented { lines.append("#EXT-X-MAP:URI=\"init-\(quality).mp4\"") }
        for index in max(0, last - 13)...max(0, last) {
            let from = start + Double(index) * 2
            let isAd = ads.contains { $0.contains(from) }
            if isAd { lines.append("#EXT-X-DATERANGE:ID=\"stitched-ad-1\",CLASS=\"twitch-stitched-ad\"") }
            lines.append("#EXT-X-PROGRAM-DATE-TIME:" + LivePlaylistRewriter.format(Date(timeIntervalSince1970: from + shift)))
            lines.append("#EXTINF:2.000," + (isAd ? "Amazon|1" : "live"))
            lines.append("\(quality)/\(index).ts?token=\(quality)")
        }
        lines.append("#EXT-X-TWITCH-PREFETCH:\(quality)/next.ts")
        var rewriter = LivePlaylistRewriter(latency: .standard)
        return DatedPlaylist(rewriter.rewrite(lines.joined(separator: "\n"), playlistURL: twitch), url: twitch)!
    }
}

extension LiveTape {
    fileprivate mutating func watch(_ stream: FakeStream, at now: Double, quality: String = "480p", replacing: Bool = false) {
        note(stream.list(at: now, quality: quality), quality: quality, now: now, replacing: replacing)
    }
}

private func listed(_ playlist: String) -> (sequence: Int, pieces: [(uri: String, seam: Int)]) {
    let lines = playlist.components(separatedBy: "\n")
    let sequence = LivePlaylistRewriter.mediaSequence(lines)
    let gone = lines.first { $0.hasPrefix("#EXT-X-DISCONTINUITY-SEQUENCE:") }.flatMap { Int($0.split(separator: ":")[1]) } ?? 0
    var seam = gone, pieces: [(uri: String, seam: Int)] = []
    for line in lines {
        if line == "#EXT-X-DISCONTINUITY" { seam += 1 }
        if line.hasPrefix("http") { pieces.append((line, seam)) }
    }
    return (sequence, pieces)
}

@Suite("Rewind tape") struct RewindTapeTests {
    @Test("Holds four and a half minutes of pieces Twitch has long taken off its playlist")
    func holdsTheLastMinutes() throws {
        let stream = FakeStream()
        var tape = LiveTape()
        for step in 0..<400 { tape.watch(stream, at: stream.start + 40 + Double(step) * 2) }
        let now = stream.start + 40 + 399 * 2
        let stretch = try #require(tape.stretch)
        #expect(now - stretch.upperBound < 5.1)
        #expect(abs(stretch.upperBound - stretch.lowerBound - LiveTape.span) <= 2)
        #expect(tape.pieces.allSatisfy { !$0.isSeam })
        #expect(tape.playlist().contains("480p/200.ts") == false)
        #expect(!tape.playlist().contains("PREFETCH"))
    }

    @Test("A sequence number keeps its address and its place among the seams through every reload", arguments: [1, 2, 3, 4])
    func reloadsNeverContradictEachOther(seed: UInt64) {
        var random = SeededGenerator(seed: seed)
        var stream = FakeStream()
        stream.isFragmented = seed.isMultiple(of: 2)
        var at = 60.0
        while at < 900 {
            let length = Double(Int.random(in: 5...45, using: &random)) * 2
            stream.ads.append((stream.start + at)...(stream.start + at + length - 1))
            at += length + Double(Int.random(in: 20...150, using: &random)) * 2
        }
        var tape = LiveTape(), known: [Int: (String, Int)] = [:], quality = "480p"
        var now = stream.start + 40
        while now < stream.start + 1000 {
            now += Double.random(in: 1.5...3, using: &random)
            if Int.random(in: 0..<40, using: &random) == 0 { quality = ["360p", "480p", "720p60"].randomElement(using: &random)! }
            if Int.random(in: 0..<60, using: &random) == 0 { now += Double.random(in: 20...80, using: &random) }
            tape.watch(stream, at: now, quality: quality)
            if Int.random(in: 0..<4, using: &random) == 0 { tape.watch(stream, at: now, quality: "160p") }
            let reload = listed(tape.playlist(opensAt: nil))
            for (offset, piece) in reload.pieces.enumerated() {
                if let before = known[reload.sequence + offset] {
                    #expect(before == (piece.uri, piece.seam))
                }
                known[reload.sequence + offset] = (piece.uri, piece.seam)
            }
            #expect(!tape.pieces.contains { piece in stream.ads.contains { $0.contains(piece.segment.start) } })
            for (piece, next) in zip(tape.pieces, tape.pieces.dropFirst()) {
                #expect(next.segment.start > piece.segment.end - LiveTape.tolerance)
                let follows = abs(next.segment.start - piece.segment.end) < LiveTape.tolerance && next.quality == piece.quality
                #expect(next.isSeam == !follows)
            }
            #expect(tape.pieces.allSatisfy { now - $0.segment.end < LiveTape.span + 8 })
        }
        #expect(known.count > 200)
    }

    @Test("Follows a change of quality without a hole, and never a playlist read once in passing")
    func followsTheQuality() throws {
        let stream = FakeStream(isFragmented: true)
        var tape = LiveTape()
        for step in 0..<30 { tape.watch(stream, at: stream.start + 40 + Double(step) * 2) }
        var now = stream.start + 40 + 58
        tape.watch(stream, at: now, quality: "720p60")
        #expect(tape.quality == "480p")
        for _ in 0..<6 {
            now += 2
            tape.watch(stream, at: now, quality: "720p60")
        }
        #expect(tape.quality == "720p60")
        let seams = tape.pieces.indices.filter { tape.pieces[$0].isSeam }
        #expect(seams.count == 1)
        let seam = try #require(seams.first)
        #expect(tape.pieces[seam].segment.start == tape.pieces[seam - 1].segment.end)
        let text = tape.playlist()
        #expect(text.components(separatedBy: "#EXT-X-MAP").count == 3)
        #expect(text.contains("#EXT-X-DISCONTINUITY\n#EXT-X-MAP:URI=\"https://video.example/live/480p/init-720p60.mp4\""))
    }

    @Test("A tape nobody plays takes the pieces both qualities have from the better one")
    func replaces() throws {
        let stream = FakeStream(isFragmented: true)
        var kept = LiveTape(), replaced = LiveTape()
        for step in 0..<3 {
            let now = stream.start + 40 + Double(step) * 2
            kept.watch(stream, at: now)
            replaced.watch(stream, at: now)
        }
        let now = stream.start + 46
        kept.watch(stream, at: now, quality: "720p60")
        replaced.watch(stream, at: now, quality: "720p60", replacing: true)
        #expect(kept.quality == "480p")
        #expect(replaced.quality == "720p60")
        #expect(replaced.pieces.first?.quality == "480p")
        #expect(replaced.pieces.filter { $0.quality == "720p60" }.count == 14)
        #expect(replaced.pieces.filter(\.isSeam).count == 1)
        for (before, after) in zip(replaced.pieces, replaced.pieces.dropFirst()) {
            #expect(abs(after.segment.start - before.segment.end) < 0.01)
        }
    }

    @Test("Goes over to a picked quality at once")
    func followsThePick() {
        let stream = FakeStream()
        var tape = LiveTape()
        for step in 0..<30 { tape.watch(stream, at: stream.start + 40 + Double(step) * 2) }
        tape.follow("360p")
        tape.watch(stream, at: stream.start + 100, quality: "360p")
        #expect(tape.quality == "360p")
        tape.watch(stream, at: stream.start + 102, quality: "480p")
        #expect(tape.quality == "360p")
    }

    @Test("Opens at a moment counted in listed picture, not in time gone by")
    func opensPastAnAd() throws {
        var stream = FakeStream()
        stream.ads = [(stream.start + 60)...(stream.start + 89)]
        var tape = LiveTape()
        for step in 0..<50 { tape.watch(stream, at: stream.start + 40 + Double(step) * 2) }
        let first = try #require(tape.stretch).lowerBound
        #expect(first == stream.start + 10 || first == stream.start + 8 || first == stream.start + 12)
        let after = tape.playlist(opensAt: stream.start + 101)
        #expect(after.contains(String(format: "#EXT-X-START:TIME-OFFSET=%.3f,PRECISE=YES", stream.start + 101 - first - 30)))
        #expect(!tape.holds(stream.start + 70))
        #expect(tape.holds(stream.start + 59.5))
        #expect(tape.playlist(opensAt: stream.start - 500).contains("EXT-X-START") == false)
    }

    @Test("A stream that starts over leaves the old one behind")
    func startsOver() throws {
        var tape = LiveTape()
        let old = FakeStream(start: 1_797_937_000), new = FakeStream(start: 1_797_936_000)
        for step in 0..<20 { tape.watch(old, at: old.start + 40 + Double(step) * 2) }
        let before = listed(tape.playlist())
        tape.watch(new, at: new.start + 60)
        #expect(try #require(tape.stretch).upperBound < old.start)
        #expect(listed(tape.playlist()).sequence == before.sequence + before.pieces.count)
    }

    @Test("Pieces go at their age through an ad break that outlasts them")
    func agesThroughAds() throws {
        var stream = FakeStream()
        stream.ads = [(stream.start + 100)...(stream.start + 600)]
        var tape = LiveTape()
        for step in 0..<230 { tape.watch(stream, at: stream.start + 40 + Double(step) * 2) }
        #expect(tape.pieces.isEmpty)
        for step in 230..<300 { tape.watch(stream, at: stream.start + 40 + Double(step) * 2) }
        #expect(try #require(tape.stretch).lowerBound >= stream.start + 600)
        #expect(tape.pieces.allSatisfy { !$0.isSeam })
    }

    @Test("A piece Twitch dates anew after an ad is held once, and none is lost")
    func knowsAPieceByItsAddress() throws {
        var stream = FakeStream()
        stream.ads = [(stream.start + 60)...(stream.start + 209)]
        var tape = LiveTape()
        for step in 0..<100 { tape.watch(stream, at: stream.start + 40 + Double(step) * 2) }
        let before = tape.pieces.count
        stream.shift = 8.83
        for step in 100..<110 { tape.watch(stream, at: stream.start + 40 + Double(step) * 2) }
        let addresses = tape.pieces.map(\.segment.url)
        #expect(Set(addresses).count == addresses.count)
        #expect(addresses.count == before + 10)
        #expect(tape.pieces.filter(\.isSeam).count == 2)
        for (piece, next) in zip(tape.pieces, tape.pieces.dropFirst()) { #expect(next.segment.start > piece.segment.end - LiveTape.tolerance) }
    }

    @Test("An ad break adds nothing, and an empty tape reaches nowhere")
    func nothingFromAds() {
        var stream = FakeStream()
        stream.ads = [(stream.start)...(stream.start + 200)]
        var tape = LiveTape()
        tape.watch(stream, at: stream.start + 80)
        #expect(tape.pieces.isEmpty)
        #expect(tape.stretch == nil)
        #expect(!tape.holds(stream.start + 70))
    }
}

@Suite("Rewind recording") struct RewindRecordingTests {
    private let address = URL(string: "https://d.example/abc_channel_1/chunked/index-dvr.m3u8")!
    private let recording = RunningRecording(id: "2965711765", createdAt: Date(timeIntervalSince1970: 1_797_930_000))

    private func text(dated: Bool, pieces: Int = 6) -> String {
        var lines = ["#EXTM3U", "#EXT-X-VERSION:6", "#EXT-X-TARGETDURATION:10", "#EXT-X-PLAYLIST-TYPE:EVENT", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-MAP:URI=\"init-0.mp4\""]
        for index in 0..<pieces {
            if dated { lines.append("#EXT-X-PROGRAM-DATE-TIME:" + LivePlaylistRewriter.format(Date(timeIntervalSince1970: 1_797_929_996.5 + Double(index) * 10))) }
            lines += ["#EXTINF:10.000,", "\(index).mp4"]
        }
        return lines.joined(separator: "\n")
    }

    @Test("Reads the recording of a live stream, and none from an offline channel or one that keeps none")
    func reads() throws {
        let live = #"{"data":{"user":{"stream":{"archiveVideo":{"id":"2965711765","createdAt":"2026-12-22T09:49:32Z","status":"RECORDING"}}}}}"#
        #expect(try RunningRecording.read(Data(live.utf8))?.id == "2965711765")
        #expect(try RunningRecording.read(Data(#"{"data":{"user":{"stream":{"archiveVideo":null}}}}"#.utf8)) == nil)
        #expect(try RunningRecording.read(Data(#"{"data":{"user":{"stream":null}}}"#.utf8)) == nil)
        #expect(try RunningRecording.read(Data(#"{"data":{"user":null}}"#.utf8)) == nil)
        let done = live.replacingOccurrences(of: "RECORDING", with: "RECORDED")
        #expect(try RunningRecording.read(Data(done.utf8)) == nil)
        let request = RunningRecording.request(login: "lumenfox")
        let body = String(decoding: try #require(request.body), as: UTF8.self)
        #expect(request.url.host == "gql.twitch.tv" && body.contains("lumenfox") && body.contains("archiveVideo"))
        #expect(String(decoding: try #require(recording.passRequest.body), as: UTF8.self).contains("2965711765"))
        #expect(recording.master(pass: .init(value: "v", signature: "s")).absoluteString.hasPrefix("https://usher.ttvnw.net/vod/2965711765.m3u8?"))
    }

    @Test("Puts a recording without dates on the stream's clock and leaves a dated one its own")
    func dates() throws {
        let undated = recording.playlist(text(dated: false), url: address)
        #expect(undated.components(separatedBy: "#EXT-X-PROGRAM-DATE-TIME").count == 2)
        #expect(recording.start(of: text(dated: false)) == 1_797_929_997)
        let dated = recording.playlist(text(dated: true), url: address)
        #expect(dated.components(separatedBy: "#EXT-X-PROGRAM-DATE-TIME").count == 7)
        #expect(recording.start(of: text(dated: true)) == 1_797_929_996.5)
        #expect(undated.contains("https://d.example/abc_channel_1/chunked/3.mp4"))
        #expect(undated.contains("URI=\"https://d.example/abc_channel_1/chunked/init-0.mp4\""))
        #expect(!undated.contains("\n3.mp4"))
    }

    @Test("Opens where it is asked to")
    func opens() {
        #expect(recording.playlist(text(dated: false), url: address, opensAt: 1_797_930_020).contains("#EXT-X-START:TIME-OFFSET=23.000,PRECISE=YES"))
        #expect(recording.playlist(text(dated: true), url: address, opensAt: 1_797_930_020).contains("#EXT-X-START:TIME-OFFSET=23.500,PRECISE=YES"))
        #expect(recording.playlist(text(dated: true), url: address, opensAt: 1_797_000_000).contains("#EXT-X-START:TIME-OFFSET=0.000,PRECISE=YES"))
        #expect(!recording.playlist(text(dated: true), url: address).contains("EXT-X-START"))
        #expect(recording.start(of: "#EXTM3U") == nil)
    }
}

@Suite("Rewind reach") struct RewindReachTests {
    private let now = 1_797_940_000.0

    private func reach(tape: Double? = 270, recording: Double? = nil, latency: Double = 10) -> RewindReach {
        RewindReach(now: now, latency: latency, tape: tape.map { (now - 4 - $0)...(now - 4) }, recording: recording.map { now - $0 })
    }

    @Test("Goes back about four and a half minutes without a recording, to the start with one")
    func furthest() {
        #expect(reach().furthest == 260)
        #expect(!reach().isRecorded)
        #expect(reach(recording: 7200).furthest == 7190)
        #expect(reach(tape: nil).furthest == 0)
        #expect(reach(tape: 8).furthest == 0)
        #expect(reach(tape: nil, recording: 7200).furthest == 7190)
        #expect(reach(tape: nil, recording: 20).furthest == 0)
    }

    @Test("A tape nobody read for minutes reaches only as far as Twitch still serves")
    func staleTape() {
        let stale = RewindReach(now: now, latency: 10, tape: now - 470 ... now - 204, recording: nil)
        #expect(stale.oldest == now - 278)
        #expect(stale.stop(at: now - 400, from: .tape) == .init(place: .tape, moment: now - 278))
        #expect(RewindReach(now: now, latency: 10, tape: now - 900 ... now - 634, recording: nil).furthest == 0)
    }

    @Test("Plays a moment from the tape while it holds it, else from the recording")
    func places() {
        let both = reach(recording: 7200)
        #expect(both.stop(at: now - 20, from: .live) == .init(place: .tape, moment: now - 20))
        #expect(both.stop(at: now - 200, from: .live) == .init(place: .tape, moment: now - 200))
        #expect(both.stop(at: now - 300, from: .live) == .init(place: .recording, moment: now - 300))
        #expect(both.stop(at: now - 9000, from: .live) == .init(place: .recording, moment: now - 7200))
    }

    @Test("Stays with what is playing when that holds the moment too")
    func stays() {
        let both = reach(recording: 7200)
        #expect(both.stop(at: now - 100, from: .recording).place == .recording)
        #expect(both.stop(at: now - 100, from: .tape).place == .tape)
        #expect(both.stop(at: now - 30, from: .recording).place == .tape)
    }

    @Test("A picture that failed once the stream was over goes on in the recording, never on the tape")
    func rescues() {
        let both = reach(recording: 7200)
        #expect(both.rescue(at: now - 100) == .init(place: .recording, moment: now - 100))
        #expect(both.rescue(at: now - 30) == nil, "the recording has not come that far")
        #expect(both.rescue(at: now - 12) == nil)
        #expect(reach().rescue(at: now - 100) == nil)
    }

    @Test("Within three seconds of live is live, and so is everything ahead of it")
    func arrives() {
        let both = reach(recording: 7200)
        #expect(both.stop(at: now - 12, from: .tape) == .init(place: .live, moment: now - 10))
        #expect(both.stop(at: now + 50, from: .recording).place == .live)
        #expect(both.stop(at: now - 14, from: .tape).place == .tape)
        #expect(both.behind(at: now + 5) == 0)
        #expect(both.behind(at: now - 70) == 60)
    }

    @Test("A moment nothing holds becomes the nearest one something does")
    func clamps() {
        #expect(reach().stop(at: now - 900, from: .live) == .init(place: .tape, moment: now - 270))
        #expect(reach(tape: 20, recording: 7200).stop(at: now - 25, from: .live) == .init(place: .tape, moment: now - 20))
        #expect(reach(tape: 20, recording: 7200).stop(at: now - 40, from: .live) == .init(place: .recording, moment: now - 43))
        #expect(reach(tape: nil).stop(at: now - 40, from: .live).place == .live)
    }

    @Test("The picture goes over to what comes next where the tape or the recording ends")
    func goesOn() {
        let both = reach(recording: 7200)
        #expect(both.next(after: .init(place: .live, moment: now - 10)) == nil)
        #expect(both.next(after: .init(place: .tape, moment: now - 60)) == nil)
        #expect(both.next(after: .init(place: .tape, moment: now - 12)) == .init(place: .live, moment: now - 10))
        #expect(both.next(after: .init(place: .recording, moment: now - 600)) == nil)
        #expect(both.next(after: .init(place: .recording, moment: now - 44)) == .init(place: .tape, moment: now - 44))
        #expect(reach(tape: nil, recording: 7200).next(after: .init(place: .recording, moment: now - 44))?.place == .live)
        #expect(reach(tape: nil).next(after: .init(place: .tape, moment: now - 44))?.place == .live)
    }

    @Test("A tape an ad break holds up ends in live, and one left standing goes on from its oldest piece or the recording")
    func goesOnFromGaps() {
        let heldUp = RewindReach(now: now, latency: 10, tape: (now - 200)...(now - 60), recording: nil)
        #expect(heldUp.next(after: .init(place: .tape, moment: now - 67))?.place == .live)
        #expect(heldUp.next(after: .init(place: .tape, moment: now - 90)) == nil)
        #expect(heldUp.next(after: .init(place: .tape, moment: now - 260)) == .init(place: .tape, moment: now - 196))
        let recorded = RewindReach(now: now, latency: 10, tape: (now - 200)...(now - 60), recording: now - 7200)
        #expect(recorded.next(after: .init(place: .tape, moment: now - 260)) == .init(place: .recording, moment: now - 260))
        #expect(recorded.next(after: .init(place: .tape, moment: now - 67)) == .init(place: .recording, moment: now - 67))
    }

    @Test("A viewer who catches up goes over sooner, as soon as the next place holds the moment")
    func hurries() {
        let both = reach(recording: 7200)
        #expect(both.hurry(from: .init(place: .live, moment: now - 10)) == nil)
        #expect(both.hurry(from: .init(place: .recording, moment: now - 60)) == .init(place: .tape, moment: now - 60))
        #expect(both.hurry(from: .init(place: .tape, moment: now - 12)) == .init(place: .live, moment: now - 10))
        #expect(reach(tape: 50, recording: 7200).hurry(from: .init(place: .recording, moment: now - 60)) == nil)
        #expect(reach(tape: nil, recording: 7200).hurry(from: .init(place: .recording, moment: now - 60)) == nil)
        let heldUp = RewindReach(now: now, latency: 10, tape: (now - 200)...(now - 60), recording: now - 7200)
        #expect(heldUp.hurry(from: .init(place: .tape, moment: now - 67)) == .init(place: .recording, moment: now - 67))
        #expect(heldUp.hurry(from: .init(place: .recording, moment: now - 52)) == nil)
    }

    @Test("The scrubber gives the last ten minutes half its track however long the stream is", arguments: [60, 260, 1200, 2400, 7200, 36_000, 180_000] as [Double])
    func scale(furthest: Double) {
        #expect(RewindScale.behind(at: 1, furthest: furthest) == 0)
        #expect(RewindScale.behind(at: 0, furthest: furthest) == furthest)
        #expect(RewindScale.behind(at: 0.5, furthest: furthest) <= 601)
        var last = furthest
        for step in 1...100 {
            let behind = RewindScale.behind(at: Double(step) / 100, furthest: furthest)
            #expect(behind < last)
            #expect(abs(RewindScale.fraction(behind: behind, furthest: furthest) - Double(step) / 100) < 0.0001)
            last = behind
        }
        #expect(RewindScale.fraction(behind: furthest * 2, furthest: furthest) == 0)
        #expect(RewindScale.behind(at: 0.3, furthest: 0) == 0)
        #expect(RewindScale.fraction(behind: 10, furthest: 0) == 1)
    }

    @Test("Chat goes back with the picture from a minute and does not flutter at the border")
    func chat() {
        #expect(!RewindChat.isBack(behind: 30, was: false))
        #expect(!RewindChat.isBack(behind: 59, was: false))
        #expect(RewindChat.isBack(behind: 61, was: false))
        #expect(RewindChat.isBack(behind: 50, was: true))
        #expect(!RewindChat.isBack(behind: 44, was: true))
    }
}

@Suite("Rewind quality") struct RewindQualityTests {
    private static func list(_ rows: [(name: String, bandwidth: Int, picture: String?, rate: Double?)]) -> [StreamQuality] {
        rows.map {
            StreamQuality(name: $0.name, url: twitch, bandwidth: $0.bandwidth, resolution: $0.picture, frameRate: $0.rate, isAudioOnly: $0.picture == nil)
        }
    }

    /// As Twitch listed one stream live and in its recording on 2026-12-23.
    private static let live = list([
        ("1080p60 (source)", 7_786_943, "1920x1080", 60), ("720p60", 3_422_999, "1280x720", 60), ("480p30", 1_327_200, "852x480", 30),
        ("360p30", 627_900, "640x360", 30), ("160p30", 216_299, "284x160", 30), ("audio_only", 160_000, nil, nil),
    ])
    private static let recorded = list([
        ("1080p60", 7_500_000, "1920x1080", 60), ("720p60", 3_100_000, "1280x720", 60), ("480p", 1_200_000, "852x480", 30),
        ("360p", 566_000, "640x360", 30), ("160p", 182_000, "284x160", 30), ("Audio Only", 206_132, nil, nil),
    ])

    @Test("Every live quality finds itself in the recording, whatever it is called there")
    func findsItself() {
        #expect(Self.live.map { $0.counterpart(in: Self.recorded)?.name } == ["1080p60", "720p60", "480p", "360p", "160p", "Audio Only"])
    }

    @Test("A quality the recording lacks gives way to the best one that takes no more data, and sound alone to the smallest picture")
    func givesWay() {
        let few = Self.recorded.filter { ["720p60", "360p"].contains($0.name) }
        #expect(Self.live.map { $0.counterpart(in: few)?.name } == ["720p60", "720p60", "360p", "360p", "360p", "360p"])
        #expect(Self.live[0].counterpart(in: []) == nil)
    }
}
