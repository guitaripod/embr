import Foundation

/// What a chat shows while the viewer is back in the stream: the messages written up to the moment on the picture. They
/// come from what this device heard itself as far as that reaches, and from the chat Twitch keeps with the recording
/// before that. Times are when a message was written, in seconds on the stream's own clock.
public nonisolated struct PastChat: Sendable {
    /// What the list has to do to show the chat as it was.
    public struct Change: Sendable, Equatable {
        /// Whether the list begins anew with `newer`, as after a jump.
        public let restarts: Bool
        public let older: [ChatMessage]
        public let newer: [ChatMessage]

        public init(restarts: Bool, older: [ChatMessage] = [], newer: [ChatMessage] = []) {
            self.restarts = restarts
            self.older = older
            self.newer = newer
        }
    }

    /// A page of the recording's chat that is wanted next.
    public struct Ask: Sendable, Equatable {
        /// The second of the recording to ask for.
        public let offset: Int
        /// Whether it is wanted for what came before the list's first message.
        public let isOlder: Bool

        public init(offset: Int, isOlder: Bool = false) {
            self.offset = offset
            self.isOlder = isOlder
        }
    }

    /// How many messages the list begins with where that many are known.
    static let opening = 200
    /// With fewer than this the tallest chat has an empty top, so the recording is asked for more.
    static let depth = 40
    /// How many more the list gets at a time while the viewer reads back.
    private static let olderAtOnce = 100
    /// How far ahead of the picture the recording's chat is read, and with how many messages waiting that is enough.
    private static let ahead: Double = 20
    private static let aheadMost = 120
    /// The picture moves this far between two looks at most, unless it jumped.
    private static let stride: Double = 8
    private static let slack: Double = 0.5
    /// What is known ends this shortly before the picture when it only has to be read on.
    private static let near: Double = 2
    /// Messages can arrive this much out of the order they were written in.
    private static let disorder: Double = 5

    private var recorded: RecordedChat?
    private var until: Double = 0
    /// From when to when the list shows every message known; nil until it begins.
    private var shown: ClosedRange<Double>?
    private var count = 0
    private var wantsOlder = false
    /// What a page asked for on their behalf holds from before the list's first message.
    private var fetched: [ChatMessage] = []
    /// Whether the list has the very first message there is.
    private var hasFirst = false
    private var goesWithout = false

    public init() {}

    /// Whether the list has begun to show the chat as it was, rather than wait for the page it begins with.
    public var hasBegun: Bool { shown != nil }

    /// Takes the chat to what was written by `moment`, going on from where it was or beginning anew after a jump. Returns
    /// whether the picture jumped, which makes a page that is on its way one of another moment.
    @discardableResult
    public mutating func move(to moment: Double, recording: RunningRecording?) -> Bool {
        if recorded?.recording != recording { recorded = recording.map(RecordedChat.init) }
        let jumps = moment < until - Self.slack || moment > until + Self.stride
        until = moment
        guard jumps || shown == nil else { return false }
        shown = nil
        wantsOlder = false
        fetched = []
        hasFirst = false
        goesWithout = false
        return jumps
    }

    /// The viewer reads back and is about to run out of messages.
    public mutating func wantOlder() {
        wantsOlder = shown != nil
    }

    /// Takes in the page `ask` was for. An older one goes straight to the list: what a page leaves out of a second that
    /// holds more than it can carry cannot be asked for, so it need not touch what is known.
    public mutating func take(_ page: RecordedChatPage, for ask: Ask, now: Double) {
        recorded?.take(page, askedAt: ask.offset, around: until, now: now, replaces: !ask.isOlder)
        guard ask.isOlder, let shown else { return }
        fetched = page.messages.filter { $0.written < shown.lowerBound }
        hasFirst = fetched.isEmpty
    }

    /// Begins with what there is, since the recording's chat could not be read.
    public mutating func goWithout() {
        goesWithout = true
    }

    /// What to change in the list now; nil while there is nothing to change or the page it begins with is on its way.
    /// - Parameter memory: every message this device heard itself, oldest first.
    public mutating func change<Memory: RandomAccessCollection>(memory: Memory) -> Change? where Memory.Element == ChatMessage, Memory.Index == Int {
        let start = memory.first?.written ?? .infinity
        guard let shown else {
            guard recorded == nil || goesWithout || reach(from: until, memoryFrom: start) != nil else { return nil }
            let first = Array(known(after: -.infinity, through: until, in: memory).suffix(Self.opening))
            self.shown = min(first.first?.written ?? until, until)...until
            count = first.count
            return Change(restarts: true, newer: first)
        }
        let through = furthest(from: shown.upperBound, memoryFrom: start)
        let newer = known(after: shown.upperBound, through: through, in: memory)
        let older = needsOlder ? older(than: shown.lowerBound, in: memory) : []
        self.shown = min(older.first?.written ?? shown.lowerBound, shown.lowerBound)...through
        count += older.count + newer.count
        if !older.isEmpty { (wantsOlder, fetched) = (false, []) }
        return older.isEmpty && newer.isEmpty ? nil : Change(restarts: false, older: older, newer: newer)
    }

    private var needsOlder: Bool { !hasFirst && (wantsOlder || count < Self.depth) }

    /// The page of the recording's chat to ask Twitch for next; nil when everything wanted is known.
    /// - Parameter start: when what this device heard itself begins.
    public func missing(memoryFrom start: Double?) -> Ask? {
        guard let recorded else { return nil }
        let start = start ?? .infinity
        guard let reach = reach(from: until, memoryFrom: start) else {
            let isNearly = recorded.known.map { $0.upperBound < until && until - $0.upperBound < Self.near } ?? false
            return Ask(offset: isNearly ? recorded.next ?? 0 : recorded.offset(at: until))
        }
        if let shown, needsOlder, !beginsWithFirst(shown.lowerBound) { return Ask(offset: recorded.offset(at: shown.lowerBound), isOlder: true) }
        guard reach < min(until + Self.ahead, start),
              recorded.messages(after: until, through: .infinity).count < Self.aheadMost else { return nil }
        return recorded.next.map { Ask(offset: $0) }
    }

    /// Whether everything from the recording's first message to `moment` is known.
    private func beginsWithFirst(_ moment: Double) -> Bool {
        recorded?.known.map { $0.lowerBound == 0 && $0.contains(moment) } ?? false
    }

    /// What is known after `from` as far as it goes without a gap, but no later than the moment on the picture. After the
    /// picture outran what was known, the chat goes on from there.
    private func furthest(from: Double, memoryFrom start: Double) -> Double {
        guard recorded != nil, reach(from: until, memoryFrom: start) == nil else { return max(from, until) }
        return max(from, min(until, reach(from: from, memoryFrom: start) ?? from))
    }

    /// Until when every message from `moment` on is known; nil when not even those at `moment` are.
    private func reach(from moment: Double, memoryFrom start: Double) -> Double? {
        if moment >= start { return .infinity }
        guard let known = recorded?.known, known.contains(moment) else { return nil }
        return known.upperBound >= start ? .infinity : known.upperBound
    }

    private func known<Memory: RandomAccessCollection>(after from: Double, through to: Double, in memory: Memory) -> [ChatMessage] where Memory.Element == ChatMessage, Memory.Index == Int {
        guard from < to else { return [] }
        let start = memory.first?.written ?? .infinity
        let joins = recorded?.known.map { $0.contains(min(to, start)) } ?? false
        let kept = joins ? recorded?.messages(after: from, through: min(to, start.nextDown)) ?? [] : []
        guard to >= start else { return Array(kept) }
        let first = memory.startIndex + memory.countWritten(through: from - Self.disorder)
        let last = memory.startIndex + memory.countWritten(through: to + Self.disorder)
        return kept + memory[first..<last].filter { $0.written > from && $0.written <= to }
    }

    /// The messages right before `moment`, from what is known or from the page fetched for them.
    private func older<Memory: RandomAccessCollection>(than moment: Double, in memory: Memory) -> [ChatMessage] where Memory.Element == ChatMessage, Memory.Index == Int {
        let isKnown = moment > memory.first?.written ?? .infinity || recorded?.known?.contains(moment) == true
        let known = isKnown ? known(after: -.infinity, through: moment.nextDown, in: memory) : []
        return Array((known.isEmpty ? fetched : known).suffix(Self.olderAtOnce))
    }
}
