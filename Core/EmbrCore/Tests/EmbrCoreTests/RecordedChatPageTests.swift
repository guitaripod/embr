import Foundation
import Testing
@testable import EmbrCore

struct RecordedChatPageTests {
    private static let page = """
    {"data":{"video":{"comments":{"edges":[
    {"node":{"id":"b2","createdAt":"2026-12-22T12:00:03.41Z","commenter":{"id":"12","login":"second_one","displayName":"セカンド"},
     "message":{"userColor":"#1E90FF","userBadges":[{"setID":"","version":""},{"setID":"subscriber","version":"12"}],
     "fragments":[{"text":"nice ","emote":null},{"text":"Kappa","emote":{"emoteID":"25"}}]}}},
    {"node":{"id":"a1","createdAt":"2026-12-22T12:00:01.123456789Z","commenter":{"id":"11","login":"first_one","displayName":"First_One"},
     "message":{"userColor":null,"userBadges":[],"fragments":[{"text":"hello there","emote":null}]}}},
    {"node":{"id":"c3","createdAt":"2026-12-22T12:00:04Z","commenter":null,"message":{"userColor":null,"userBadges":[],"fragments":[{"text":"gone","emote":null}]}}},
    {"node":{"id":"d4","createdAt":"2026-12-22T12:00:05.5Z","commenter":{"id":"14","login":"no_words","displayName":null},"message":{"userColor":null,"userBadges":null,"fragments":[]}}},
    {"node":{"id":"e5","createdAt":"2026-12-22T12:00:06.7Z","commenter":{"id":"15","login":"no_name","displayName":null},"message":{"userColor":null,"userBadges":null,"fragments":[{"text":"hi","emote":{"emoteID":""}}]}}}
    ],"pageInfo":{"hasNextPage":true,"hasPreviousPage":false}}}}}
    """

    @Test("A page of a recording's chat reads as the messages were in the live chat")
    func readsAPage() throws {
        let page = try RecordedChatPage.read(Data(Self.page.utf8), channelID: "77")
        #expect(page.messages.map(\.id) == ["a1", "b2", "e5"])
        #expect(page.messages.map(\.plainText) == ["hello there", "nice Kappa", "hi"])
        #expect(page.messages.map(\.author.displayName) == ["First_One", "セカンド", "no_name"])
        #expect(page.messages.allSatisfy { $0.channelID == "77" })
        #expect(page.messages[1].badges == [MessageBadge(setID: "subscriber", id: "12")])
        #expect(page.messages[1].fragments.last == .emote(TwitchEmoteRef(id: "25", text: "Kappa")))
        #expect(abs(page.messages[1].written - page.messages[0].written - 2.286_543) < 0.001)
        #expect(page.hasLater && !page.hasEarlier)
    }

    @Test("A second past the end of the chat has nothing; a recording that is gone is an error")
    func tellsNothingFromAnError() throws {
        let past = try RecordedChatPage.read(Data(#"{"data":{"video":{"comments":null}}}"#.utf8), channelID: "77")
        #expect(past == RecordedChatPage(messages: [], hasEarlier: true, hasLater: false))
        for refusal in [#"{"data":{"video":null}}"#, #"{"errors":[{"message":"failed integrity check"}],"data":{"video":{"comments":null}}}"#, #"{"errors":[{"message":"service timeout"}]}"#] {
            #expect(throws: APIError.self) { try RecordedChatPage.read(Data(refusal.utf8), channelID: "77") }
        }
    }

    @Test("It is asked for by the recording and the second, without an account")
    func asksForASecond() throws {
        let request = RecordedChatPage.request(recording: "2645", offset: 1234)
        let body = try #require(request.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect((body["variables"] as? [String: Any])?["offset"] as? Int == 1234)
        #expect((body["variables"] as? [String: Any])?["id"] as? String == "2645")
        #expect(request.headers["Authorization"] == nil && request.headers["Client-ID"] != nil)
    }
}
