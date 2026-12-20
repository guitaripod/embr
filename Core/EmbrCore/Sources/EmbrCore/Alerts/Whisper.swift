import Foundation

/// One whisper, to or from the viewer.
public nonisolated struct Whisper: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let partner: ActivityChannel
    public let text: String
    public let at: Date
    public let isOutgoing: Bool

    public init(id: String, partner: ActivityChannel, text: String, at: Date, isOutgoing: Bool) {
        self.id = id
        self.partner = partner
        self.text = text
        self.at = at
        self.isOutgoing = isOutgoing
    }

    nonisolated struct Event: Decodable {
        struct Body: Decodable { let text: String }
        let from_user_id: String
        let from_user_login: String
        let from_user_name: String
        let whisper_id: String
        let whisper: Body
    }

    /// Reads EventSub's `user.whisper.message` event.
    public static func received(_ data: Data, at now: Date) throws -> Whisper {
        let event = try JSONDecoder().decode(Event.self, from: data)
        return Whisper(
            id: event.whisper_id,
            partner: ActivityChannel(id: event.from_user_id, login: event.from_user_login, name: event.from_user_name),
            text: event.whisper.text,
            at: now,
            isOutgoing: false
        )
    }
}

/// Whispers gathered into one conversation per person, the latest conversation first.
public nonisolated struct WhisperThread: Sendable, Equatable, Hashable, Identifiable {
    public let partner: ActivityChannel
    public let messages: [Whisper]
    public let unread: Int

    public var id: String { partner.id }
    public var latest: Whisper? { messages.last }

    public static func threads(_ whispers: [Whisper], readThrough: [String: Date]) -> [WhisperThread] {
        Dictionary(grouping: whispers, by: \.partner.id)
            .compactMap { _, messages -> WhisperThread? in
                let sorted = messages.sorted { $0.at < $1.at }
                guard let last = sorted.last else { return nil }
                let seen = readThrough[last.partner.id] ?? .distantPast
                let unread = sorted.filter { !$0.isOutgoing && $0.at > seen }.count
                let partner = sorted.last(where: { !$0.isOutgoing })?.partner ?? last.partner
                return WhisperThread(partner: partner, messages: sorted, unread: unread)
            }
            .sorted { ($0.latest?.at ?? .distantPast) > ($1.latest?.at ?? .distantPast) }
    }
}
