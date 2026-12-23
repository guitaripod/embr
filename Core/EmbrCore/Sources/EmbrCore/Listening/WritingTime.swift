import Foundation

/// How many seconds after they were said words can be read on this device, learned from the newest lines: as far behind
/// live as the picture has to play for nearly every line to be there when it is heard.
public struct WritingTime: Sendable, Equatable {
    /// Nil until enough lines have come to say.
    public var needed: Double? { known.map { $0 + readAhead } }
    /// How many seconds before the picture gets to them words have to be there: some where the player draws them. What the
    /// device needs to write them stays the same, so what is needed changes with this at once.
    public var readAhead = 0.0
    private var known: Double?
    private var times: [Double] = []

    /// A few minutes of someone who talks.
    static let window = 60
    static let fewest = 12
    private static let nearlyAll = 0.95
    /// A line is there this long before its first word.
    private static let margin = 0.25
    /// More time is asked for as soon as it is missed, and less only when a whole window needs that much less, so the
    /// picture does not go to and fro.
    private static let less = 1.5

    public init() {}

    /// Takes in a line that could be read `seconds` after its first word was said, while the picture played `latency`
    /// seconds behind live. One that came later than any wait would help says nothing.
    public mutating func add(_ seconds: Double, playingAt latency: Double) {
        guard seconds + readAhead <= latency + LivePace.most else { return }
        times = times.suffix(Self.window - 1) + [seconds]
        guard times.count >= Self.fewest else { return }
        let nearly = times.sorted()[Int(Double(times.count) * Self.nearlyAll) - 1]
        let found = ((nearly + Self.margin) * 2).rounded(.up) / 2
        guard let known else { return self.known = found }
        if found > known || (times.count == Self.window && found <= known - Self.less) { self.known = found }
    }
}
