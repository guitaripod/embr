import Foundation

/// Keeps chat back while a TV plays the stream, which it does farther behind live than a phone: chat cheers a goal the
/// TV has yet to show. A message waits until the picture is about where the stream was for most of the people writing.
///
/// What the viewer writes, and what names or answers them, never waits: a conversation goes on at its own speed.
public nonisolated struct ChatHold: Sendable {
    /// Most viewers see the stream a few seconds late themselves and take a moment to write, so chat fits a picture that
    /// is this much behind live.
    public static let usual = 4.0
    /// Nothing waits longer than this, however far behind the TV is.
    public static let most = 45.0
    /// Holding chat for less than this is not worth the trouble.
    public static let least = 1.5
    /// A chat too fast to hold whole lets its oldest waiting messages go.
    public static let capacity = 3000
    /// The wait follows the picture in steps of at least this, so chat does not breathe with every measurement.
    private static let step = 1.0
    private static let samples = 5

    /// How many seconds a message waits, 0 while chat runs free.
    public private(set) var wait = 0.0
    /// Each waiting message with the moment its wait began: when it was written, or when it came if its own clock is ahead.
    private var held: [(message: ChatMessage, since: Date)] = []
    private var recent: [Double] = []
    private let viewer: String?

    public var waiting: [ChatMessage] { held.map(\.message) }

    public init(viewer: String?) {
        self.viewer = viewer?.lowercased()
    }

    /// Takes in how far behind live the TV's picture is.
    public mutating func follow(latency: Double) {
        recent = (recent + [latency]).suffix(Self.samples)
        let middle = recent.sorted()[recent.count / 2]
        let wanted = min(max(0, middle - Self.usual), Self.most)
        guard wanted >= Self.least else { return wait = 0 }
        if wait == 0 || abs(wanted - wait) >= Self.step { wait = wanted }
    }

    /// Lets chat run free again and hands over everything that waited.
    public mutating func end() -> [ChatMessage] {
        defer { (held, recent, wait) = ([], [], 0) }
        return waiting
    }

    /// Takes in messages as they arrive and returns the ones to show now, in order.
    public mutating func take(_ messages: [ChatMessage], now: Date) -> [ChatMessage] {
        guard wait > 0 || !held.isEmpty else { return messages }
        var shown: [ChatMessage] = []
        for message in messages {
            if isForViewer(message) { shown.append(message) } else { held.append((message, min(message.timestamp, now))) }
        }
        if held.count > Self.capacity { held.removeFirst(held.count - Self.capacity) }
        return release(now: now) + shown
    }

    /// The messages whose moment has come.
    public mutating func release(now: Date) -> [ChatMessage] {
        let count = held.prefix { $0.since.addingTimeInterval(wait) <= now }.count
        guard count > 0 else { return [] }
        defer { held.removeFirst(count) }
        return held.prefix(count).map(\.message)
    }

    /// A message a moderator removed before anyone saw it here is never shown.
    public mutating func drop(where matches: (ChatMessage) -> Bool) {
        held.removeAll { matches($0.message) }
    }

    private func isForViewer(_ message: ChatMessage) -> Bool {
        guard let viewer else { return false }
        if message.author.login.lowercased() == viewer || message.reply?.parentLogin.lowercased() == viewer { return true }
        return message.fragments.contains { fragment in
            guard case .mention(let person) = fragment else { return false }
            return person.login.lowercased() == viewer
        }
    }
}
