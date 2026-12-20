import EmbrCore
import Foundation
import Testing

@testable import Embr

@MainActor
@Suite struct ChatPresenceTests {
    private func message(_ id: String, from login: String, at seconds: TimeInterval = 0) -> ChatMessage {
        ChatMessage(
            id: id,
            channelID: "c",
            timestamp: Date(timeIntervalSince1970: 1_800_000_000 + seconds),
            author: ChatUser(id: "id-\(login)", login: login, displayName: login),
            fragments: [.text("hi")]
        )
    }

    @Test func countsAMessageOnceWhenBackfillRepeatsIt() {
        let presence = ChatPresence()
        presence.record([message("a", from: "fan"), message("b", from: "fan", at: 1)])
        presence.record([message("b", from: "fan", at: 1), message("c", from: "other", at: 2)])
        let fan = presence.roster.chatter(for: ChatUser(id: "id-fan", login: "fan", displayName: "fan"))
        #expect(fan?.messageCount == 2)
        #expect(presence.roster.count == 2)
    }

    @Test func leavesOutBlockedChatters() {
        let presence = ChatPresence()
        presence.record([message("a", from: "fan"), message("b", from: "troll")])
        presence.block(["id-troll"])
        presence.record([message("c", from: "troll", at: 3)])
        #expect(presence.roster.sections().flatMap(\.chatters).map(\.user.login) == ["fan"])
    }

    @Test func announcesArrivalsOnceForABurst() async throws {
        let presence = ChatPresence()
        var announced = 0
        let subscription = presence.changes.sink { announced += 1 }
        for index in 0..<20 {
            presence.record([message("m\(index)", from: "fan\(index)")])
        }
        try await Task.sleep(for: .milliseconds(700))
        #expect(announced == 1)
        subscription.cancel()
    }

    @Test func topFacesAreTheMostTalkativeAndKeepTheirSeats() {
        let presence = ChatPresence()
        presence.record([
            message("a1", from: "ana"), message("a2", from: "ana", at: 1),
            message("b1", from: "ben", at: 2), message("b2", from: "ben", at: 3), message("b3", from: "ben", at: 4),
            message("c1", from: "cy", at: 5), message("d1", from: "dee", at: 6), message("d2", from: "dee", at: 7)
        ])
        let first = ChatterFace.top(in: presence.roster) { _ in nil }
        #expect(first.map(\.userID) == ["id-ben", "id-ana", "id-dee"])
        presence.record([message("c2", from: "cy", at: 8), message("c3", from: "cy", at: 9), message("c4", from: "cy", at: 10)])
        let next = ChatterFace.top(in: presence.roster) { _ in nil }
        #expect(next.map(\.userID) == ["id-cy", "id-ben", "id-ana"])
        #expect(ChatterFace.seated(next, keeping: first).map(\.userID) == ["id-ben", "id-ana", "id-cy"])
        #expect(ChatterFace.seated(first, keeping: []).map(\.userID) == first.map(\.userID))
    }
}
