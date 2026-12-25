import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

@MainActor
@Suite struct FloatingPlayerTests {
    private let shape = FloatingPlayerShape(width: 378, chat: 60)

    private func message(_ second: Int) -> ChatMessage {
        ChatMessage(
            id: "m\(second)", channelID: "c", timestamp: Date(timeIntervalSince1970: Double(second)),
            author: ChatUser(id: "7", login: "paperfox", displayName: "PaperFox"), fragments: [.text("line \(second)")]
        )
    }

    @Test func thePictureKeepsItsShapeAndGrowsAllTheWay() {
        #expect(shape.open > shape.folded)
        var last: CGFloat = 0
        for height in stride(from: shape.folded, through: shape.open, by: 4) {
            let picture = shape.picture(at: height)
            #expect(abs(picture.width * 9 / 16 - picture.height) < 0.01)
            #expect(picture.width >= last)
            last = picture.width
        }
        #expect(shape.progress(at: 0) == 0 && shape.progress(at: shape.open + 90) == 1)
    }

    @Test func aFingerLeadsItUpAndDownAndBeyondItsTallestItHoldsBack() {
        #expect(shape.drawn(-20, canOpen: true) == 0)
        #expect(shape.drawn(120, canOpen: true) == 120)
        #expect(shape.drawn(shape.open + 100, canOpen: true) == shape.open + 30)
        #expect(shape.drawn(shape.folded + 100, canOpen: false) == shape.folded + 30)
    }

    @Test func aPullDownFoldsFirstAndClosesOnlyFromFolded() {
        #expect(shape.landing(at: shape.open - 90, velocity: 0, wasOpen: true, canOpen: true) == .folded)
        #expect(shape.landing(at: shape.folded + 20, velocity: 2_000, wasOpen: true, canOpen: true) == .folded)
        #expect(shape.landing(at: shape.folded - 10, velocity: 900, wasOpen: false, canOpen: true) == .closed)
        #expect(shape.landing(at: shape.folded - 10, velocity: 0, wasOpen: false, canOpen: true) == .folded)
    }

    @Test func aPullUpOpensItAndAFartherOneOpensTheChannel() {
        #expect(shape.landing(at: shape.open - 20, velocity: 0, wasOpen: false, canOpen: true) == .open)
        #expect(shape.landing(at: shape.folded + 10, velocity: -900, wasOpen: false, canOpen: true) == .open)
        #expect(shape.landing(at: shape.open + 80, velocity: 0, wasOpen: true, canOpen: true) == .channel)
        #expect(shape.landing(at: shape.folded + 80, velocity: 0, wasOpen: false, canOpen: false) == .channel)
    }

    @Test func itOpensOnlyWhereARoomKeepsEnoughOfTheWindow() {
        var dock = FloatingPlayerDock(width: 378, base: 62, room: shape.open + FloatingPlayerShape.roomAbove)
        #expect(dock.canOpen(shape))
        dock.room -= 1
        #expect(!dock.canOpen(shape))
        dock.room = 2_000
        dock.allowsOpen = false
        #expect(!dock.canOpen(shape))
    }

    @Test func itsLinesAreTheNewestNobodyRemovedAndThoseOfTheMomentOnThePicture() async {
        let store = MessageStore(settings: .default, currentUserLogin: nil, filter: ContentFilter(userTerms: []))
        _ = await store.updateWidth(320)
        _ = await store.append((1...8).map(message))
        _ = await store.applyModeration(.deleted, messageID: "m7")
        #expect(await store.newest(3).map(\.id) == ["m5", "m6", "m8"])
        #expect(await store.newest(3, by: 4.5).map(\.id) == ["m2", "m3", "m4"])
        #expect(await store.newest(3, by: 0.5).isEmpty)
    }
}
