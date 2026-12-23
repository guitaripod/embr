import Foundation

/// The last minutes of a live stream as Twitch listed them: the address of every complete piece of the quality that
/// plays, so the viewer can go back in a stream nobody records. Twitch takes a piece off its playlist after about 28
/// seconds and still serves it until 297 to 346 seconds after it was made (seven of seven streams, 2026-12-22); the tape
/// is that difference, and it holds addresses only, never a picture.
///
/// The tape is one line of pieces. When the player changes quality the tape changes with it, once the quality it was
/// following has not grown for `patience` seconds, because around a change the player reads both playlists.
public nonisolated struct LiveTape: Sendable, Equatable {
    public struct Piece: Sendable, Equatable {
        public let segment: DatedPlaylist.Segment
        public let quality: String
        /// Whether it does not follow on from the piece before it: an ad was shown between them, the quality changed or
        /// nobody was reading. AVPlayer loses the stream's clock on fragmented MP4 when such a seam is not declared.
        public let isSeam: Bool
        fileprivate let date: String

        init(segment: DatedPlaylist.Segment, quality: String, isSeam: Bool) {
            self.segment = segment
            self.quality = quality
            self.isSeam = isSeam
            date = LivePlaylistRewriter.format(Date(timeIntervalSince1970: segment.start))
        }
    }

    /// How far back a piece is still listed. Twitch lets the first ones go at 297 seconds.
    public static let span: Double = 270
    /// How long the followed quality may stand still before the tape follows another.
    static let patience: Double = 6
    /// How far the next piece may begin from the end of the last and still follow on from it.
    static let tolerance: Double = 0.1
    /// A clock that jumps back this far is another broadcast, so the tape starts over.
    static let setback: Double = 30

    public private(set) var pieces: [Piece] = []
    private var sequence = 0
    private var seamsGone = 0
    /// How far the newest piece's end was behind the device's clock when it was read, which places the pieces' ages on
    /// that clock through an ad break, when Twitch lists nothing new to tell the time by.
    private var lag: Double?
    /// The quality the viewer picked, which the tape goes over to at once.
    private var picked: String?

    public init() {}

    /// The moment the tape begins at and the one it has reached, on the stream's clock.
    public var stretch: ClosedRange<Double>? {
        guard let first = pieces.first, let last = pieces.last, first.segment.start <= last.segment.end else { return nil }
        return first.segment.start...last.segment.end
    }

    public var quality: String? { pieces.last?.quality }

    /// Takes the next pieces from `quality`, without waiting for the one it follows to stand still.
    public mutating func follow(_ quality: String) {
        picked = quality == self.quality ? nil : quality
    }

    /// Whether `moment` lies in a piece the tape holds, and not in a hole an ad left.
    public func holds(_ moment: Double) -> Bool {
        pieces.contains { $0.segment.start - Self.tolerance <= moment && moment < $0.segment.end }
    }

    /// Takes in what `playlist`, a reload of the live playlist of `quality` without its ads and without the segments
    /// Twitch is still writing, lists beyond what the tape already holds at `now` by the device's clock.
    ///
    /// A piece is known by its address as well as by its date: some time after an ad Twitch dates the pieces it lists anew,
    /// 1.77 seconds later for every ad, and up to nine seconds would be shown twice (measured 2026-12-23).
    ///
    /// A tape nobody plays can go over to a better quality at once and take the pieces they both have from it
    /// (`replacing`): a stream starts in a low quality for a few seconds, and going back to its first half minute would
    /// show just that. A tape that plays keeps every piece at its address, or AVPlayer stops.
    public mutating func note(_ playlist: DatedPlaylist, quality: String, now: Double, replacing: Bool = false) {
        defer { if let lag { forget(before: now - lag - Self.span) } }
        guard let newest = playlist.segments.last else { return }
        if let end = pieces.last?.segment.end, newest.end < end - Self.setback { startOver() }
        if let last = pieces.last, last.quality != quality {
            guard replacing || quality == picked || newest.end - last.segment.end >= Self.patience else { return }
            if replacing, let oldest = playlist.segments.first { pieces.removeAll { $0.segment.start >= oldest.start - Self.tolerance } }
        }
        for segment in playlist.segments {
            let last = pieces.last
            if let last, segment.start <= last.segment.end - Self.tolerance { continue }
            if pieces.contains(where: { $0.segment.url == segment.url }) { continue }
            let follows = last.map {
                segment.start - $0.segment.end < Self.tolerance && $0.quality == quality && $0.segment.initialization == segment.initialization
            } ?? true
            pieces.append(Piece(segment: segment, quality: quality, isSeam: !follows))
            lag = now - segment.end
            if quality == picked { picked = nil }
        }
    }

    /// The tape as a live media playlist, which AVPlayer plays from anywhere in it and that grows with every reload.
    /// The first reload opens it at `moment`; it slides at its old end exactly as Twitch's own playlist does.
    public func playlist(opensAt moment: Double? = nil) -> String {
        let longest = pieces.map { Int($0.segment.duration.rounded()) }.max() ?? 0
        var lines = [
            "#EXTM3U", "#EXT-X-VERSION:6", "#EXT-X-TARGETDURATION:\(max(2, longest))",
            "#EXT-X-MEDIA-SEQUENCE:\(sequence)", "#EXT-X-DISCONTINUITY-SEQUENCE:\(seamsGone)",
        ]
        if let moment, let offset = offset(of: moment) {
            lines.append("#EXT-X-START:TIME-OFFSET=" + String(format: "%.3f", offset) + ",PRECISE=YES")
        }
        var initialization: URL?
        for piece in pieces {
            if piece.isSeam { lines.append("#EXT-X-DISCONTINUITY") }
            if let map = piece.segment.initialization, map != initialization {
                lines.append("#EXT-X-MAP:URI=\"\(map.absoluteString)\"")
            }
            initialization = piece.segment.initialization
            lines.append("#EXT-X-PROGRAM-DATE-TIME:" + piece.date)
            lines.append("#EXTINF:" + String(format: "%.3f", piece.segment.duration) + ",")
            lines.append(piece.segment.url.absoluteString)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// How many seconds of listed picture lie before `moment`, which is less than the time gone by when an ad cut a hole.
    private func offset(of moment: Double) -> Double? {
        guard let stretch, stretch.contains(moment) else { return nil }
        var offset = 0.0
        for piece in pieces {
            if moment < piece.segment.end { return offset + max(0, moment - piece.segment.start) }
            offset += piece.segment.duration
        }
        return nil
    }

    private mutating func forget(before moment: Double) {
        let gone = pieces.prefix { $0.segment.end <= moment }
        guard !gone.isEmpty else { return }
        sequence += gone.count
        seamsGone += gone.filter(\.isSeam).count
        pieces.removeFirst(gone.count)
    }

    private mutating func startOver() {
        sequence += pieces.count
        seamsGone += pieces.filter(\.isSeam).count
        pieces = []
    }
}
