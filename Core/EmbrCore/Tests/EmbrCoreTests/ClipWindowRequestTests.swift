import Foundation
import Testing
@testable import EmbrCore

/// A source that answers only the windowed clips request and records the window it was asked for.
private final class WindowRecorder: TwitchAPIProviding, @unchecked Sendable {
    struct Unused: Error {}

    private let lock = NSLock()
    private var windows: [(since: Date?, until: Date?)] = []

    var asked: [(since: Date?, until: Date?)] { lock.withLock { windows } }

    func clips(broadcasterID: String, after: String?, first: Int, since: Date?, until: Date?) async throws -> Page<Clip> {
        lock.withLock { windows.append((since, until)) }
        return Page(items: [])
    }

    func clips(broadcasterID: String, after: String?, first: Int) async throws -> Page<Clip> { throw Unused() }
    func topStreams(after: String?, first: Int) async throws -> Page<LiveStream> { throw Unused() }
    func streams(gameID: String, after: String?, first: Int) async throws -> Page<LiveStream> { throw Unused() }
    func followedStreams(userID: String, after: String?, first: Int) async throws -> Page<LiveStream> { throw Unused() }
    func streams(userIDs: [String]) async throws -> [LiveStream] { throw Unused() }
    func topCategories(after: String?, first: Int) async throws -> Page<GameCategory> { throw Unused() }
    func searchCategories(query: String, after: String?, first: Int) async throws -> Page<GameCategory> { throw Unused() }
    func searchChannels(query: String, liveOnly: Bool, after: String?, first: Int) async throws -> Page<ChannelInfo> { throw Unused() }
    func user(login: String) async throws -> TwitchUser? { throw Unused() }
    func users(ids: [String]) async throws -> [TwitchUser] { throw Unused() }
    func channelInfo(broadcasterID: String) async throws -> ChannelInfo? { throw Unused() }
    func videos(userID: String, after: String?, first: Int) async throws -> Page<VideoOnDemand> { throw Unused() }
    func followedChannels(userID: String, after: String?, first: Int) async throws -> Page<FollowedChannel> { throw Unused() }
    func globalEmotes() async throws -> [Emote] { throw Unused() }
    func channelEmotes(broadcasterID: String) async throws -> [Emote] { throw Unused() }
    func globalBadges() async throws -> [Badge] { throw Unused() }
    func channelBadges(broadcasterID: String) async throws -> [Badge] { throw Unused() }
    func roomState(broadcasterID: String, moderatorID: String?) async throws -> RoomState { throw Unused() }
    func sendMessage(broadcasterID: String, senderID: String, text: String, replyParentMessageID: String?) async throws -> SendResult {
        throw Unused()
    }
    func banUser(broadcasterID: String, moderatorID: String, userID: String, duration: Int?, reason: String?) async throws { throw Unused() }
    func unbanUser(broadcasterID: String, moderatorID: String, userID: String) async throws { throw Unused() }
    func deleteMessage(broadcasterID: String, moderatorID: String, messageID: String?) async throws { throw Unused() }
    func resolveHeldMessage(moderatorID: String, messageID: String, allow: Bool) async throws { throw Unused() }
    func resolveUnbanRequest(broadcasterID: String, moderatorID: String, requestID: String, approve: Bool, note: String?) async throws {
        throw Unused()
    }
    func moderatedChannelIDs(userID: String) async throws -> Set<String> { throw Unused() }
}

struct ClipWindowRequestTests {
    @Test func aCallerHoldingTheProtocolReachesTheSourcesOwnWindowedRequest() async throws {
        let recorder = WindowRecorder()
        let api: any TwitchAPIProviding = recorder
        let since = Date(timeIntervalSince1970: 1_800_000_000)
        let until = since.addingTimeInterval(90 * 86_400)
        _ = try await api.clips(broadcasterID: "1", after: nil, first: 60, since: since, until: until)
        let asked = try #require(recorder.asked.first)
        #expect(asked.since == since)
        #expect(asked.until == until)
    }

    @Test func aWindowedClipsRequestNamesBothEnds() throws {
        let factory = HelixRequestFactory(clientID: "abc123")
        let since = Date(timeIntervalSince1970: 1_800_000_000)
        let request = factory.clips(
            broadcasterID: "9", first: 60, startedAt: since, endedAt: since.addingTimeInterval(90 * 86_400), token: "t")
        let components = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        #expect(items["started_at"] == "2027-01-15T08:00:00Z")
        #expect(items["ended_at"] == "2027-04-15T08:00:00Z")
    }
}
