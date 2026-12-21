import EmbrCore
import Foundation
import Testing

@testable import Embr

/// A refresh redraws the rows that changed and leaves the rest alone.
struct StreamBookTests {
    private static func stream(_ id: String, viewers: Int = 100) -> LiveStream {
        LiveStream(
            id: id, userID: "u" + id, userLogin: id, userName: id, gameID: "1", gameName: "Chess", title: "Hello",
            viewerCount: viewers, startedAt: Date(timeIntervalSinceReferenceDate: 0), language: "en", thumbnailURLTemplate: "")
    }

    @Test func namesOnlyTheStreamsWhoseDetailsChanged() {
        var book = StreamBook()
        _ = book.take([Self.stream("a"), Self.stream("b")])
        let taken = book.take([Self.stream("b", viewers: 250), Self.stream("a"), Self.stream("c")])
        #expect(taken.order == ["b", "a", "c"])
        #expect(taken.changed == ["b"])
        #expect(book["b"]?.viewerCount == 250)
    }

    @Test func forgetsAStreamThatEnded() {
        var book = StreamBook()
        _ = book.take([Self.stream("a"), Self.stream("b")])
        _ = book.take([Self.stream("b")])
        #expect(book["a"] == nil)
    }

    @Test func listsAStreamTwitchSentTwiceOnce() {
        var book = StreamBook()
        let taken = book.take([Self.stream("a"), Self.stream("a", viewers: 7)])
        #expect(taken.order == ["a"])
        #expect(taken.changed.isEmpty)
        #expect(book["a"]?.viewerCount == 100)
    }
}
