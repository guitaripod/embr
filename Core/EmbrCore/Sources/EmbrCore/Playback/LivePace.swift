import Foundation

/// How a live stream gets a few seconds farther behind live, and back again, without a jump: it plays a little slower
/// until it is there and a little faster on its way back, which nobody hears.
///
/// AVPlayer takes a picture that comes to the newest second it may play at more than normal speed for one at its end and
/// stops it (measured on iOS 27.3, December 2026). That second moves on by a piece at a time, so a picture on its way back,
/// and one of a viewer who catches up at twice the speed, eases off before it. Every change of speed also costs the picture
/// up to a tenth of a second (measured on an iPad Pro, December 2026), which takes two seconds at the faster pace to win
/// back, so it hurries only when it can for longer than that. It may stay a few seconds behind where the stream plays by
/// itself.
public struct LivePace: Sendable, Equatable {
    /// How many seconds behind live something on the page needs the picture at least, or nil.
    public var needed: Double?
    /// How fast the viewer watches.
    public var speed = 1.0
    /// How fast the picture plays now.
    public var rate: Double { ahead == .enough ? hurry : min(1, hurry) }
    /// The viewer watches faster than there is stream for.
    public var isShort: Bool { speed > 1 && ahead == .short }
    /// How fast the picture would play with any amount of stream ahead of it.
    private var hurry: Double { wish * speed }
    private var wish = 1.0
    private var ahead = Ahead.unknown
    /// How far behind live the stream plays by itself.
    public private(set) var natural: Double?
    /// The picture left its own place for what was needed and is not back there yet.
    private var isAway = false
    private var last: Look?

    private struct Look: Equatable {
        let latency: Double
        let nearest: Double
    }

    /// Whether there is stream enough ahead of the picture to play it faster than normal.
    private enum Ahead: Equatable {
        case unknown, short, enough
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
    /// With less than this many seconds ahead of it the picture eases off, and it hurries only with more than the second:
    /// the two that go by until the next piece comes in, and enough for a quarter of a minute's hurry. At a viewer's speed
    /// they go by that much faster.
    private static let close = 0.8
    private static let clear = 3.5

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
        defer { easeOff(with: latency - nearest) }
        guard let before, abs(latency - before.latency) < Self.jump else { return wish = 1 }
        let natural = isAway ? natural ?? latency : latency
        self.natural = natural
        let goal = natural + added, isAsNearAsItCan = latency <= min(nearest, before.nearest)
        if latency < goal - (wish < 1 ? 0 : Self.slack) {
            wish = Self.slower
            isAway = true
        } else if isAway, !isAsNearAsItCan, latency > goal + (wish > 1 ? 0 : Self.slack) {
            wish = Self.faster
        } else {
            wish = 1
            isAway = added > 0
        }
    }

    /// Takes in how many seconds are ahead of the picture up to the newest it may play. Asked more often than where the
    /// picture is, since a new piece may be late.
    public mutating func easeOff(with seconds: Double) {
        guard hurry > 1 else { return ahead = .unknown }
        ahead = seconds < (ahead == .enough ? Self.close : Self.clear) * max(1, speed) ? .short : .enough
    }

    /// The picture stands, or plays something this has no say in.
    public mutating func rest() {
        wish = 1
        last = nil
    }

    /// Something else is put on, and nobody knows yet how much of it is ahead of the picture.
    public mutating func begin() {
        rest()
        ahead = .unknown
    }

    /// The picture is put where it belongs at once instead of on its way: how many seconds farther behind live than by
    /// itself that is.
    public mutating func place() -> Double {
        rest()
        isAway = added > 0
        return added
    }
}
