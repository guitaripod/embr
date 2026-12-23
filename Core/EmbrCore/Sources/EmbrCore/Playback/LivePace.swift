import Foundation

/// How a live stream gets a few seconds farther behind live, and back again, without a jump: it plays a little slower
/// until it is there and a little faster on its way back, which nobody hears.
public struct LivePace: Sendable, Equatable {
    /// How many seconds behind live something on the page needs the picture at least, or nil.
    public var needed: Double?
    /// How fast the picture plays until the next look.
    public private(set) var rate = 1.0
    /// How far behind live the stream plays by itself.
    public private(set) var natural: Double?
    /// The picture left its own place for what was needed and is not back there yet.
    private var isAway = false
    private var last: Look?

    private struct Look: Equatable {
        let latency: Double
        let nearest: Double
    }

    /// The most a picture is kept back by.
    public static let most = 5.0
    private static let slower = 0.95
    private static let faster = 1.05
    /// As near as this is there.
    private static let slack = 0.2
    /// A picture that moved by more than this between two looks was put somewhere else or stood still, so it is looked
    /// at once more before anything is made of where it is.
    private static let jump = 1.0

    public init() {}

    /// How many seconds farther behind live than by itself the stream plays for someone who needs `needed`.
    public func added(for needed: Double?) -> Double {
        guard let natural, let needed else { return 0 }
        return max(0, min(needed - natural, Self.most))
    }

    /// How many seconds farther behind live than by itself the picture belongs.
    public var added: Double { added(for: needed) }

    /// Where the picture belongs, in seconds behind live, or nil while that is where it plays by itself.
    public var goal: Double? {
        guard let natural, isAway || added > 0 else { return nil }
        return natural + added
    }

    /// Takes in how many seconds behind live the picture plays, and how near to live it could play as the stream comes in
    /// now. The `rate` it should play at from here is set by it.
    public mutating func look(at latency: Double, nearest: Double = 0) {
        let before = last
        last = Look(latency: latency, nearest: nearest)
        guard let before, abs(latency - before.latency) < Self.jump else { return rate = 1 }
        let natural = isAway ? natural ?? latency : latency
        self.natural = natural
        let goal = natural + added, isAsNearAsItCan = latency <= min(nearest, before.nearest)
        if latency < goal - (rate < 1 ? 0 : Self.slack) {
            rate = Self.slower
            isAway = true
        } else if isAway, !isAsNearAsItCan, latency > goal + (rate > 1 ? 0 : Self.slack) {
            rate = Self.faster
        } else {
            rate = 1
            isAway = added > 0
        }
    }

    /// The picture stands, or plays something this has no say in.
    public mutating func rest() {
        rate = 1
        last = nil
    }

    /// The picture is put where it belongs at once instead of on its way: how many seconds farther behind live than by
    /// itself that is.
    public mutating func place() -> Double {
        rest()
        isAway = added > 0
        return added
    }
}
