import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

/// The chat's list while the device is turned.
@MainActor
struct ChatListTurnTests {
    private func message(_ number: Int) -> ChatMessage {
        ChatMessage(
            id: "m\(number)", channelID: "c", timestamp: Date(timeIntervalSinceNow: Double(number) - 200),
            author: ChatUser(id: "7", login: "u7", displayName: "U7"),
            fragments: [.text("message \(number) is a sentence long enough to take one more line in a narrow chat than in a wide one")]
        )
    }

    /// Going to full screen squeezes the list flat and gives it its new place in one animation. UIKit keeps the cells of
    /// before aside, out of reach of a reload, and shows them again when the chat is read back, without asking for them.
    @Test func aCellThatComesBackWithAnOldRowIsDrawnAnew() async throws {
        let channel = ChannelInfo(id: "c", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "", title: "", language: "en")
        let room = AppContainer.shared.makeChatRoom(channel: channel, loggedIn: false, mode: .sample)
        let model = ChatViewModel(room: room, currentUserLogin: "me")
        let chat = ChatViewController(viewModel: model, isAnonymous: true)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 314, height: 380))
        window.rootViewController = chat
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let list = try #require(chat.view.subviews.compactMap { $0 as? UICollectionView }.first)
        _ = await model.store.updateWidth(list.bounds.width)
        let (snapshot, _) = try #require(await model.store.append((0 ..< 20).map(message)))
        model.snapshotSubject.send(snapshot)
        let index = IndexPath(item: 0, section: 0)
        for _ in 0 ..< 100 where list.cellForItem(at: index) == nil {
            try await Task.sleep(for: .milliseconds(20))
            list.layoutIfNeeded()
        }

        let cell = try #require(list.cellForItem(at: index) as? MessageCell)
        let row = try #require(chat.appliedRows.last), laidOut = try #require(row.laidOut)
        #expect(cell.draws(laidOut, of: row.message))
        let wide = MessageLayout(width: 402, settings: .default, catalog: EmoteCatalog(), badges: BadgeCatalog(), currentUserLogin: nil).layout(row.message)
        #expect(wide.height < laidOut.height)
        cell.configure(with: wide, message: row.message, images: AppContainer.shared.images, animator: EmoteAnimator())
        #expect(!cell.draws(laidOut, of: row.message))
        chat.collectionView(list, willDisplay: cell, forItemAt: index)
        #expect(cell.draws(laidOut, of: row.message))
    }
}
