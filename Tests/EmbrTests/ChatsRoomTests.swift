import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

/// How the Chats tab spends its screen: the capsules in the bar's own row and the chat down to the bar at its foot.
@MainActor
@Suite struct ChatsRoomTests {
    private struct Room {
        let window: UIWindow
        let stack: RoomNavigationController
        let page: ChatsViewController

        @MainActor
        init(letters: UIContentSizeCategory = .large) throws {
            let model = ChatsModel(defaults: try #require(UserDefaults(suiteName: "ChatsRoomTests")))
            model.seedForScreenshots(["LumenFox", "PixelPilgrim", "NorthernCrane"].map { ChatsModel.Entry(id: $0, login: $0.lowercased(), name: $0) })
            page = ChatsViewController(model: model)
            page.navigationItem.leftBarButtonItems = [UIBarButtonItem(systemItem: .bookmarks), UIBarButtonItem(systemItem: .search)]
            stack = RoomNavigationController(rootViewController: page)
            window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
            window.traitOverrides.preferredContentSizeCategory = letters
            window.rootViewController = stack
            window.isHidden = false
            for _ in 0 ..< 3 {
                page.view.setNeedsLayout()
                window.layoutIfNeeded()
            }
        }
    }

    /// An iPad's bar has its rooms in the middle, so the capsules have a row of their own there.
    @Test(.enabled(if: UIDevice.current.userInterfaceIdiom == .phone))
    func theCapsulesStandInTheBarsRowAndCanBeTouchedThere() throws {
        let room = try Room()
        defer { room.window.isHidden = true }
        let bar = room.stack.navigationBar, strip = try #require(room.page.strip)
        let place = strip.convert(strip.bounds, to: bar)
        #expect(room.page.standsInBarRow)
        #expect(bar.bounds.contains(CGPoint(x: place.midX, y: place.midY)))
        #expect(room.page.head <= bar.convert(bar.bounds, to: room.page.view).maxY + 4)
        #expect(!bar.point(inside: CGPoint(x: bar.bounds.midX, y: bar.bounds.midY), with: nil))
        #expect(bar.point(inside: CGPoint(x: 30, y: bar.bounds.midY), with: nil))
        #expect(room.page.navigationItem.leftBarButtonItems?.map(\.isHidden) == [false, true])
        room.page.leaveBarRow()
        #expect(bar.point(inside: CGPoint(x: bar.bounds.midX, y: bar.bounds.midY), with: nil))
    }

    /// An iPhone Air is a wide window on its side, and upright again the page's name was put over the capsules.
    @Test(.enabled(if: UIDevice.current.userInterfaceIdiom == .phone))
    func thePagesNameStaysOutOfTheCapsulesRowAfterATurn() throws {
        let room = try Room()
        defer { room.window.isHidden = true }
        for width in [UIUserInterfaceSizeClass.regular, .compact] {
            room.window.traitOverrides.horizontalSizeClass = width
            room.page.view.setNeedsLayout()
            room.window.layoutIfNeeded()
            #expect(!(room.page.navigationItem.titleView is FittingTitleView))
        }
        #expect(room.page.standsInBarRow)
    }

    /// Beside an iPad's sidebar Mentions is only its sign, and elsewhere it has its name. When a turn was taken back before
    /// it was over, the capsule kept the width of the one with the words of the other, its sign pulled wide.
    @Test func mentionsHasItsNameAgainWhenATurnIsTakenBack() async throws {
        let room = try Room()
        defer { room.window.isHidden = true }
        let strip = try #require(room.page.strip)
        let mentions = { try #require(strip.cellForItem(at: IndexPath(item: 0, section: 0))) }
        let words = { try #require(try mentions().descendants(of: UILabel.self).first { $0.text == String(localized: "Mentions", bundle: .main) }) }
        let stood = room.page.standsInBarRow
        let width = try mentions().bounds.width
        for _ in 0 ..< 3 {
            for stands in [!stood, stood] {
                UIView.animate(withDuration: 0.3) {
                    room.page.standsInBarRow = stands
                    room.page.updateStrip(animated: false)
                    strip.layoutIfNeeded()
                }
            }
        }
        try await Task.sleep(for: .milliseconds(500))
        #expect(try words().isHidden == stood)
        #expect(abs(try mentions().bounds.width - width) < 1)
    }

    /// Upright again after a turn, iOS 26 and later laid the blur of a list's edge over the whole chat.
    @Test func noEdgeOfAChatIsBlurred() throws {
        guard #available(iOS 26.0, *) else { return }
        let channel = ChannelInfo(id: "c", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "", title: "", language: "en")
        let room = AppContainer.shared.makeChatRoom(channel: channel, loggedIn: true, mode: .sample)
        let chat = ChatViewController(viewModel: ChatViewModel(room: room, currentUserLogin: "me"), isAnonymous: false, currentUserLogin: "me")
        chat.loadViewIfNeeded()
        let list = try #require(chat.collectionView)
        #expect(list.topEdgeEffect.isHidden && list.bottomEdgeEffect.isHidden)
    }

    @Test func largeLettersGiveTheCapsulesARowOfTheirOwn() throws {
        let room = try Room(letters: .extraExtraExtraLarge)
        defer { room.window.isHidden = true }
        let bar = room.stack.navigationBar, strip = try #require(room.page.strip)
        #expect(!room.page.standsInBarRow)
        #expect(strip.convert(strip.bounds, to: bar).minY >= bar.bounds.maxY - 1)
        #expect(room.page.navigationItem.leftBarButtonItems?.map(\.isHidden) == [false, false])
        #expect(bar.point(inside: CGPoint(x: bar.bounds.midX, y: bar.bounds.midY), with: nil))
    }

    /// Without a keyboard on the screen, as with a hardware one, the open message field used to be laid under the tab bar.
    @Test func aChatAndItsFieldEndOverTheBarAtTheFoot() throws {
        let channel = ChannelInfo(id: "c", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "", title: "", language: "en")
        let room = AppContainer.shared.makeChatRoom(channel: channel, loggedIn: true, mode: .sample)
        let chat = ChatViewController(viewModel: ChatViewModel(room: room, currentUserLogin: "me"), isAnonymous: false, currentUserLogin: "me")
        chat.setComposerDock(.foot)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = chat
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let list = try #require(chat.collectionView)
        #expect(list.contentInset.top == ChatMetrics.rowVertical + ChatMetrics.footRoom)

        chat.additionalSafeAreaInsets.bottom = 60
        chat.view.setNeedsLayout()
        window.layoutIfNeeded()
        let bar = chat.view.safeAreaInsets.bottom
        #expect(list.frame.maxY == chat.view.bounds.maxY)
        #expect(abs(list.contentInset.top - bar - ChatMetrics.rowVertical) < 1)

        chat.composerOpen = true
        chat.applyComposerPlacement(animated: false)
        #expect(chat.composer.frame.maxY <= chat.view.bounds.maxY - bar + 0.5)
        #expect(list.frame.maxY <= chat.composer.frame.minY + 0.5)
    }

    /// The chat hears a tap before or after the message under the finger does, and opens its field with it.
    @Test func theTapThatOpensTheFieldOpensNothingElse() throws {
        let channel = ChannelInfo(id: "c", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "", title: "", language: "en")
        let room = AppContainer.shared.makeChatRoom(channel: channel, loggedIn: true, mode: .sample)
        let chat = ChatViewController(viewModel: ChatViewModel(room: room, currentUserLogin: "me"), isAnonymous: false, currentUserLogin: "me")
        chat.setComposerDock(.foot)
        chat.loadViewIfNeeded()
        #expect(chat.placesNeedHold)
        chat.touchBeganAtFoot = true
        chat.composerOpen = true
        #expect(chat.placesNeedHold)
        chat.touchBeganAtFoot = nil
        #expect(!chat.placesNeedHold)
    }
}
