import Foundation

/// What was said, as a list to read and to go back in. While the picture is live the list ends with the words on it,
/// since the device hears a stream before its viewer does. Once the viewer is back in the stream the part ahead of the
/// picture is there too, up to the live moment, so they can read on or jump to it.
public struct SaidList: Sendable, Equatable {
    public let lines: [SpokenLine]
    /// The line the picture is at: the one being said, or the last one said before it.
    public let current: SpokenLine.ID?

    /// A line is on the picture this long before its time, which is known to a few tenths of a second.
    private static let nearly = 0.3

    /// - Parameters:
    ///   - picture: the moment on the picture, nil until the player knows.
    ///   - end: the last moment a viewer can have seen, nil for a past broadcast, which is all there.
    public init(of ledger: SpokenLedger, picture: Double?, until end: Double?) {
        current = picture.flatMap { ledger.line(at: $0 + Self.nearly)?.id }
        lines = end.map { Array(ledger.lines(until: $0 + Self.nearly)) } ?? ledger.lines
    }

    /// The lines with `query` in them, in the words on screen or in those that were spoken, without regard to case and
    /// accents.
    public func lines(with query: String, text: (SpokenLine) -> String) -> [SpokenLine] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return lines }
        return lines.filter { line in
            text(line).localizedStandardContains(wanted) || line.translation != nil && line.spoken.localizedStandardContains(wanted)
        }
    }
}
