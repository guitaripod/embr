import Foundation

/// The segments a media playlist offers, each with the moment it begins. Built from a live playlist that
/// `LivePlaylistRewriter` has already read, so ads are gone; read in Hyper, the two segments Twitch is still writing are
/// listed too, and a segment keeps its address when Twitch renames it.
///
/// Times are seconds on the stream's own clock: the program date (seconds since 1970) on a live stream and on its
/// running recording, which share it, and the position in the video where a playlist states no dates.
public struct DatedPlaylist: Sendable, Equatable {
    public struct Segment: Sendable, Equatable {
        public let sequence: Int
        public let url: URL
        public let start: Double
        public let duration: Double
        /// The initialization segment of fragmented MP4, nil for a transport stream.
        public let initialization: URL?

        public var end: Double { start + duration }
    }

    public let segments: [Segment]
    /// False once Twitch has closed the playlist, so nothing more will be said in it.
    public let isGrowing: Bool

    /// Nil for a text that is no media playlist. A playlist that holds nothing but an ad has no segments.
    /// - Parameter dated: false for a past broadcast, which the page tells time in by the position in the video, whatever
    ///   dates its playlist states.
    public init?(_ text: String, url: URL, dated: Bool = true) {
        guard text.hasPrefix("#EXTM3U"), !LivePlaylistRewriter.isMaster(text) else { return nil }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var segments: [Segment] = []
        var sequence = LivePlaylistRewriter.mediaSequence(lines)
        var position = 0.0
        var pending: Double?
        var initialization: URL?
        for line in lines {
            if dated, line.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:") {
                position = LivePlaylistRewriter.date(String(line.dropFirst("#EXT-X-PROGRAM-DATE-TIME:".count)))?.timeIntervalSince1970 ?? position
            } else if line.hasPrefix("#EXT-X-MAP:") {
                initialization = Self.quoted("URI", in: line).flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
            } else if line.hasPrefix("#EXTINF:") {
                pending = LivePlaylistRewriter.duration(of: line)
                if LivePlaylistRewriter.title(of: line).contains("Amazon") {
                    self.segments = []
                    isGrowing = true
                    return
                }
            } else if let duration = pending, !line.isEmpty, !line.hasPrefix("#") {
                if let address = URL(string: line.trimmingCharacters(in: .whitespaces), relativeTo: url)?.absoluteURL {
                    segments.append(Segment(sequence: sequence, url: address, start: position, duration: duration, initialization: initialization))
                }
                sequence += 1
                position += duration
                pending = nil
            }
        }
        self.segments = segments
        isGrowing = !lines.contains { $0.hasPrefix("#EXT-X-ENDLIST") }
    }

    /// The segment after `sequence`, or the first one still listed when Twitch has already let that go.
    public func segment(after sequence: Int) -> Segment? {
        segments.first { $0.sequence > sequence }
    }

    /// The segment playing at `time`, or the first or last one when `time` lies outside the playlist.
    public func segment(at time: Double) -> Segment? {
        segments.last { $0.start <= time } ?? segments.first
    }

    private static func quoted(_ key: String, in line: String) -> String? {
        guard let range = line.range(of: key + "=\"") else { return nil }
        let rest = line[range.upperBound...]
        return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
    }
}
