import Foundation

/// The three ways a feed of clips from the channels someone follows can be ordered. Each answers a
/// different question, which is why none of them is a sort control on the same list: Fresh is "what
/// happened while I was away", Top is "what were the good moments this week", Catch up is "I was gone
/// for a month".
public enum ClipFeedMode: String, CaseIterable, Sendable, Equatable {
    case fresh
    case top
    case catchUp
}

/// What a tape refuses to do. Every number here exists because of a way a feed of short video goes
/// bad: the same channel twice in a row, one prolific channel drowning out a quiet one, three clips
/// of one game, or last month's clips presented as news.
public struct ClipTapeRules: Sendable, Equatable {
    /// No two picks in a row from one channel.
    public var separatesBroadcasters = true
    /// How far back to look for a channel's own clips before one more is refused.
    public var broadcasterWindow = 20
    public var broadcasterLimit = 3
    /// How far back to look for a game's clips, and how many may appear in that window. A clip whose
    /// category Twitch did not report is exempt.
    public var gameWindow = 5
    public var gameLimit = 2
    /// A channel that has not appeared in this many picks is served before one that just did, which
    /// is the only fairness a small channel gets against a large one.
    public var quietAfter = 30
    public var catchUpWindow: TimeInterval = 90 * 24 * 60 * 60
    /// What "this week" means, widened until something is found: a follow list that clips rarely
    /// should still have a Top rather than an empty screen. The narrowest window with clips wins, and
    /// the widest is a month — the 90-day shelf belongs to Catch up, and a Top fed by a 30-day sweep
    /// could never fill a quarter of clips.
    public var topWindows: [TimeInterval] = [7, 30].map { Double($0) * 24 * 60 * 60 }

    public init() {}

    /// The deepest range a network sweep must fetch for `mode`: as far back as that order's own
    /// shelves ask. Fresh sweeps a week because it is answering "since I last looked", Top a month
    /// because that is as wide as its ladder goes, and Catch up the full three-month window. Fetching
    /// less would leave the mode with clips it would have taken; fetching more downloads clips only
    /// another order can hold.
    public func fetchWindow(for mode: ClipFeedMode) -> TimeInterval {
        switch mode {
        case .fresh: return Self.days(7)
        case .top: return Self.days(30)
        case .catchUp: return Self.days(90)
        }
    }

    /// A number of days as a `TimeInterval`, the unit every window above is measured in.
    private static func days(_ count: Int) -> TimeInterval {
        Double(count) * 24 * 60 * 60
    }
}

/// Turns a pool of clips into a tape: unseen, ordered by the mode's question, then interleaved so no
/// channel and no game dominates it. A pure function of its inputs, so the same pool and history
/// always produce the same tape and every rule can be tested without a network or a simulator.
public enum ClipTape {
    /// The clips that go on screen, at most `limit` of them.
    ///
    /// - Parameters:
    ///   - pool: everything fetched for the channels the viewer follows, in any order.
    ///   - seen: every clip id the viewer has already been shown. A seen clip never comes back.
    ///   - recent: the broadcasters of the last few picks, newest last, so quiet channels go first.
    public static func compose(
        mode: ClipFeedMode,
        pool: [Clip],
        seen: Set<String>,
        recent: [String] = [],
        now: Date,
        limit: Int = 40,
        rules: ClipTapeRules = ClipTapeRules()
    ) -> [Clip] {
        let candidates = ordered(mode: mode, pool: pool, seen: seen, now: now, rules: rules)
        guard !candidates.isEmpty, limit > 0 else { return [] }
        let quiet = Set(recent.suffix(max(0, rules.quietAfter)))
        let firstTimers = candidates.filter { !quiet.contains($0.broadcasterID) }
        let returning = candidates.filter { quiet.contains($0.broadcasterID) }
        var picks: [Clip] = []
        picks.reserveCapacity(min(limit, candidates.count))
        var remaining = firstTimers + returning
        while picks.count < limit, !remaining.isEmpty {
            guard let index = nextIndex(in: remaining, after: picks, rules: rules) else { break }
            picks.append(remaining.remove(at: index))
        }
        return picks
    }

    /// The tape `mode` would compose from `pool` as if the viewer had seen nothing, in the mode's own
    /// order and under the same interleaving rules.
    ///
    /// A normal tape still never repeats a seen clip; this is the explicit replay only, for a viewer
    /// who has watched everything and asked to see the best again. `compose` with the same arguments
    /// keeps that promise and returns nothing.
    public static func replay(
        mode: ClipFeedMode,
        pool: [Clip],
        now: Date,
        limit: Int = 60,
        rules: ClipTapeRules = ClipTapeRules()
    ) -> [Clip] {
        compose(mode: mode, pool: pool, seen: [], now: now, limit: limit, rules: rules)
    }

    /// How many clips in `pool` the viewer has not been shown, filtered the way `mode` filters. What
    /// the header counts and what "you're caught up" measures.
    public static func unseenCount(
        mode: ClipFeedMode,
        pool: [Clip],
        seen: Set<String>,
        now: Date,
        rules: ClipTapeRules = ClipTapeRules()
    ) -> Int {
        ordered(mode: mode, pool: pool, seen: seen, now: now, rules: rules).count
    }

    private static func ordered(
        mode: ClipFeedMode,
        pool: [Clip],
        seen: Set<String>,
        now: Date,
        rules: ClipTapeRules
    ) -> [Clip] {
        var unique: [Clip] = []
        var ids = Set<String>()
        for clip in pool where !seen.contains(clip.id) && ids.insert(clip.id).inserted {
            unique.append(clip)
        }
        switch mode {
        case .fresh:
            return unique.sorted { left, right in
                if left.createdAt != right.createdAt { return left.createdAt > right.createdAt }
                return left.id < right.id
            }
        case .top:
            let inWindow = rules.topWindows
                .lazy
                .map { window in unique.filter { within($0, now: now, window: window) } }
                .first { !$0.isEmpty } ?? []
            return inWindow
                .sorted { left, right in
                    if left.viewCount != right.viewCount { return left.viewCount > right.viewCount }
                    if left.createdAt != right.createdAt { return left.createdAt > right.createdAt }
                    return left.id < right.id
                }
        case .catchUp:
            return unique
                .filter { within($0, now: now, window: rules.catchUpWindow) }
                .sorted { left, right in
                    if left.createdAt != right.createdAt { return left.createdAt < right.createdAt }
                    return left.id < right.id
                }
        }
    }

    private static func within(_ clip: Clip, now: Date, window: TimeInterval) -> Bool {
        clip.createdAt <= now && now.timeIntervalSince(clip.createdAt) <= window
    }

    /// The next candidate that fits. The rules give way one at a time when the pool cannot satisfy
    /// them — the game cap first, then the channel cap, then the separation — because a shorter tape
    /// would be worse than a slightly repetitive one. Being seen never gives way.
    private static func nextIndex(in candidates: [Clip], after picks: [Clip], rules: ClipTapeRules) -> Int? {
        for level in 0...3 {
            if let index = candidates.firstIndex(where: { fits($0, after: picks, rules: rules, level: level) }) {
                return index
            }
        }
        return nil
    }

    private static func fits(_ clip: Clip, after picks: [Clip], rules: ClipTapeRules, level: Int) -> Bool {
        if level < 3, rules.separatesBroadcasters, let last = picks.last, last.broadcasterID == clip.broadcasterID {
            return false
        }
        if level < 2 {
            let window = picks.suffix(max(0, rules.broadcasterWindow))
            let count = window.filter { $0.broadcasterID == clip.broadcasterID }.count
            if count >= rules.broadcasterLimit { return false }
        }
        if level < 1, !clip.gameID.isEmpty {
            let window = picks.suffix(max(0, rules.gameWindow))
            let count = window.filter { $0.gameID == clip.gameID }.count
            if count >= rules.gameLimit { return false }
        }
        return true
    }
}
