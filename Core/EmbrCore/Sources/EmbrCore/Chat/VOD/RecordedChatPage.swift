import Foundation

/// A page of the chat Twitch keeps with a recording, read straight from Twitch and without anybody's account. It holds
/// about 56 messages, some fifteen from before the second asked for and the rest from it on, so a page asked for at
/// either end of what is known joins it without a gap. The messages carry the ids and times they had in the live chat.
public nonisolated struct RecordedChatPage: Sendable, Equatable {
    public let messages: [ChatMessage]
    /// Whether the recording's chat begins before this page.
    public let hasEarlier: Bool
    /// Whether more follows it by now.
    public let hasLater: Bool

    public init(messages: [ChatMessage], hasEarlier: Bool, hasLater: Bool) {
        self.messages = messages
        self.hasEarlier = hasEarlier
        self.hasLater = hasLater
    }

    public static func request(recording id: String, offset: Int) -> HTTPRequest {
        let body = Request(operationName: "RecordedChat", variables: .init(id: id, offset: offset), query: query)
        return HTTPRequest(
            method: .post,
            url: ChannelEventsGQL.endpoint,
            headers: ["Client-ID": GQLPlayback.webClientID, "Content-Type": "application/json"],
            body: (try? TwitchJSON.encoder.encode(body)) ?? Data()
        )
    }

    /// Twitch answers with no comments at all for a second far past the end of what was written.
    public static func read(_ data: Data, channelID: String) throws -> RecordedChatPage {
        let response = try TwitchJSON.decode(Response.self, from: data)
        guard let video = response.data?.video, video.comments != nil || response.errors?.isEmpty != false else {
            throw APIError.decoding("Twitch gave no chat for this recording: \(response.errors?.first?.message ?? "nothing said")")
        }
        return RecordedChatPage(
            messages: (video.comments?.edges ?? []).compactMap { $0.node?.message(channelID: channelID) }.sorted { $0.timestamp < $1.timestamp },
            hasEarlier: video.comments?.pageInfo?.hasPreviousPage ?? true,
            hasLater: video.comments?.pageInfo?.hasNextPage ?? false
        )
    }

    private static let query = """
    query RecordedChat($id: ID!, $offset: Int) { video(id: $id) { comments(first: 100, contentOffsetSeconds: $offset) { \
    edges { node { id createdAt commenter { id login displayName } message { userColor userBadges { setID version } \
    fragments { text emote { emoteID } } } } } pageInfo { hasNextPage hasPreviousPage } } } }
    """

    private struct Request: Encodable {
        struct Variables: Encodable {
            let id: String
            let offset: Int
        }

        let operationName: String
        let variables: Variables
        let query: String
    }

    private struct Response: Decodable {
        struct Payload: Decodable { let video: Video? }
        struct Video: Decodable { let comments: Comments? }
        struct Comments: Decodable {
            let edges: [Edge]?
            let pageInfo: PageInfo?
        }
        struct Edge: Decodable { let node: Comment? }
        struct PageInfo: Decodable {
            let hasNextPage: Bool?
            let hasPreviousPage: Bool?
        }

        struct Failure: Decodable { let message: String? }

        let data: Payload?
        let errors: [Failure]?
    }

    private struct Comment: Decodable {
        struct Commenter: Decodable {
            let id: String
            let login: String
            let displayName: String?
        }
        struct Badge: Decodable {
            let setID: String?
            let version: String?
        }
        struct Emote: Decodable { let emoteID: String? }
        struct Fragment: Decodable {
            let text: String?
            let emote: Emote?
        }
        struct Message: Decodable {
            let userColor: String?
            let userBadges: [Badge]?
            let fragments: [Fragment]?
        }

        let id: String
        let createdAt: Date
        let commenter: Commenter?
        let message: Message?

        /// Nil for a comment whose author is gone or that has no words left. A viewer without a badge comes with one
        /// that has no name.
        func message(channelID: String) -> ChatMessage? {
            let fragments = (message?.fragments ?? []).compactMap { fragment -> ChatFragment? in
                guard let text = fragment.text, !text.isEmpty else { return nil }
                guard let emote = fragment.emote?.emoteID, !emote.isEmpty else { return .text(text) }
                return .emote(TwitchEmoteRef(id: emote, text: text))
            }
            guard let commenter, !fragments.isEmpty else { return nil }
            return ChatMessage(
                id: id,
                channelID: channelID,
                timestamp: createdAt,
                author: ChatUser(
                    id: commenter.id, login: commenter.login, displayName: commenter.displayName ?? commenter.login,
                    color: message?.userColor.flatMap(ChatColor.init(hex:))
                ),
                fragments: fragments,
                badges: (message?.userBadges ?? []).compactMap { badge in
                    guard let set = badge.setID, !set.isEmpty, let version = badge.version else { return nil }
                    return MessageBadge(setID: set, id: version)
                }
            )
        }
    }
}
