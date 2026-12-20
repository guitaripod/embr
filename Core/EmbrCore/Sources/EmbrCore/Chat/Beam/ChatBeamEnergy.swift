import Foundation

/// How lively the beam is at a moment, from the messages that reached the chat: each one lifts it a little and sends
/// a spark up at a place along it, a surge (a sub, a cheer, a raid) lifts it all the way and sweeps it end to end,
/// and all of it settles back on its own. Worked out from times alone, so the beam's drawing thread asks for any
/// moment without keeping a clock of its own.
public nonisolated struct ChatBeamEnergy: Sendable, Equatable {
    public struct Spark: Sendable, Equatable {
        /// Where along the beam it rises, from 0 at the leading edge to 1 at the trailing one.
        public let position: Double
        public let born: Double
        public let strength: Double
    }

    public private(set) var sparks: [Spark] = []
    public private(set) var lastSurge: Double?
    private var lift: Double = 0
    private var liftAt: Double = 0
    private var seed: UInt64

    /// The sparks kept for the shader, newest last.
    public static let sparkCapacity = 8
    /// How long a spark takes to rise and fade.
    public static let sparkLife: Double = 1.4
    /// How long half of a lift takes to settle.
    public static let halfLife: Double = 0.9
    /// What one message adds to the lift.
    public static let liftPerMessage: Double = 0.14

    public init(seed: UInt64 = 0x9E3779B97F4A7C15) {
        self.seed = seed == 0 ? 1 : seed
    }

    /// The lift at `time`, from 0 at rest to 1 in a flood of messages or a surge.
    public func level(at time: Double) -> Double {
        let elapsed = max(0, time - liftAt)
        return lift * pow(0.5, elapsed / Self.halfLife)
    }

    /// Seconds since the last surge, or nil when there has been none.
    public func surgeAge(at time: Double) -> Double? {
        lastSurge.map { max(0, time - $0) }
    }

    /// Notes `count` messages arriving at `time`. A batch adds one spark per message up to the room left, so a chat
    /// that floods still shows separate sparks rather than one blur.
    public mutating func note(messages count: Int, at time: Double) {
        guard count > 0 else { return }
        settle(at: time)
        lift = min(1, lift + Self.liftPerMessage * Double(count) * Self.damping(lift))
        for _ in 0..<min(count, Self.sparkCapacity) {
            let position = 0.06 + next() * 0.88
            let strength = 0.55 + next() * 0.45
            sparks.append(Spark(position: position, born: time, strength: strength))
        }
        prune(at: time)
    }

    /// Notes a surge at `time`: the beam lifts all the way and a sweep runs along it.
    public mutating func surge(at time: Double) {
        settle(at: time)
        lift = 1
        lastSurge = time
        prune(at: time)
    }

    /// The sparks still in the air at `time`, at most ``sparkCapacity``, newest last.
    public func liveSparks(at time: Double) -> [Spark] {
        sparks.filter { time - $0.born < Self.sparkLife && time >= $0.born }
    }

    private mutating func settle(at time: Double) {
        lift = level(at: time)
        liftAt = time
    }

    private mutating func prune(at time: Double) {
        sparks.removeAll { time - $0.born >= Self.sparkLife }
        if sparks.count > Self.sparkCapacity { sparks.removeFirst(sparks.count - Self.sparkCapacity) }
    }

    /// Less is added the livelier it already is, so a busy chat glows without pinning at full.
    private static func damping(_ lift: Double) -> Double {
        1 - lift * 0.6
    }

    /// A step of xorshift64*, so the sparks' places are the same for the same seed and the tests can count on them.
    private mutating func next() -> Double {
        seed ^= seed >> 12
        seed ^= seed << 25
        seed ^= seed >> 27
        let value = seed &* 2685821657736338717
        return Double(value >> 11) / Double(1 << 53)
    }
}
