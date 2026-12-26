import EmbrCore
import Testing
import UIKit

@testable import Embr

/// A stream goes into the floating player as its page begins to leave, stands there at once, and is where it was when the
/// viewer stays after all.
@MainActor
@Suite struct LeavingStreamTests {
    private static let channel = ChannelInfo(
        id: "6784940198", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "",
        title: "Glass Foundry", language: "en", tags: [], isLive: true
    )

    private func openPage() throws -> (page: ChannelViewController, video: VideoViewController) {
        PlaybackSession.shared.stop()
        let page = ChannelViewController(channel: Self.channel)
        page.loadViewIfNeeded()
        return (page, try #require(page.player))
    }

    private func close(_ video: VideoViewController) {
        PlaybackSession.shared.stop()
        video.endSessionOwnership()
        video.teardownPlayerIfNeeded()
    }

    private func openRooms() -> (rooms: RootTabBarController, window: UIWindow) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)), rooms = RootTabBarController()
        window.rootViewController = rooms
        window.isHidden = false
        window.layoutIfNeeded()
        return (rooms, window)
    }

    @Test func underAFingerTheStreamStaysOnItsPageAndIsStillThereWhenItTurnsAround() throws {
        let (page, video) = try openPage(), session = PlaybackSession.shared
        #expect(page.handOffPlayback(underFinger: true))
        #expect(session.isUnderFinger && session.player === video)
        #expect(page.player === video && video.parent === page)
        page.stayWithPlayback()
        #expect(!session.isRunning && !session.isUnderFinger)
        #expect(page.player === video && !video.didTeardownPlayer && !video.isMiniPlayer)
        close(video)
    }

    @Test func aFingerThatLetsGoHandsTheStreamOver() throws {
        let (page, video) = try openPage(), session = PlaybackSession.shared
        #expect(page.handOffPlayback(underFinger: true))
        #expect(page.handOffPlayback())
        #expect(session.player === video && !session.isUnderFinger)
        #expect(page.player == nil && page.hasHandedOff && video.parent !== page)
        close(video)
    }

    @Test func aPageThatStaysAfterItHandedTheStreamOverHasItBack() throws {
        let (page, video) = try openPage(), session = PlaybackSession.shared
        #expect(page.handOffPlayback())
        #expect(page.player == nil)
        page.stayWithPlayback()
        #expect(page.player === video && video.parent === page && video.view.superview != nil)
        #expect(!session.isRunning && !page.hasHandedOff && !video.isMiniPlayer && !video.didTeardownPlayer)
        close(video)
    }

    @Test func thePlayerStandsThereAtOnceWithTheRoomsClearOfIt() throws {
        let (page, video) = try openPage(), (rooms, window) = openRooms(), player = rooms.floatingPlayer
        #expect(player.view.isHidden && player.covers == 0)
        #expect(page.handOffPlayback())
        #expect(!player.view.isHidden && player.attached === video)
        #expect(player.covers > 0 && player.view.frame.height >= player.covers)
        #expect(player.view.layer.animationKeys()?.isEmpty != false)
        if UIDevice.current.userInterfaceIdiom == .phone {
            #expect(rooms.roomStacks.allSatisfy { $0.additionalSafeAreaInsets.bottom == player.covers })
        }
        close(video)
        window.isHidden = true
    }

    @Test func aPlayerThatRisesComesIntoTheRoomKeptForIt() throws {
        let store = SettingsStore.shared, before = store.current
        defer { store.update { $0 = before } }
        store.update { $0.floatingPlayerRisesEnabled = true }
        let (page, video) = try openPage(), (rooms, window) = openRooms(), player = rooms.floatingPlayer
        #expect(page.handOffPlayback())
        #expect(!player.view.isHidden && player.attached === video && player.covers > 0)
        #expect(Motion.reduced || player.view.layer.animationKeys()?.isEmpty == false)
        if UIDevice.current.userInterfaceIdiom == .phone {
            #expect(rooms.roomStacks.allSatisfy { $0.additionalSafeAreaInsets.bottom == player.covers })
        }
        close(video)
        window.isHidden = true
    }

    @Test func aPlayerThatIsThereTakesItsNewSizeFromTheSettings() async throws {
        let store = SettingsStore.shared, before = store.current
        defer { store.update { $0 = before } }
        store.update { $0.floatAsStandard() }
        let (page, video) = try openPage(), (rooms, window) = openRooms(), player = rooms.floatingPlayer
        #expect(page.handOffPlayback())
        let open = player.covers
        store.update { $0.floatingChatLines = 4 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!player.restsOpen || player.covers > open)
        store.update { $0.leavingStream = .small }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!player.restsOpen && player.covers < open)
        #expect(player.view.frame.height >= player.covers)
        close(video)
        window.isHidden = true
    }

    @Test func underAFingerThePlayerHasOnlyAStillAndTakesNoTouches() throws {
        let (page, video) = try openPage(), (rooms, window) = openRooms(), player = rooms.floatingPlayer
        #expect(page.handOffPlayback(underFinger: true))
        #expect(player.covers > 0 && player.attached == nil && !player.view.isUserInteractionEnabled)
        #expect(page.handOffPlayback())
        #expect(player.attached === video && player.view.isUserInteractionEnabled)
        close(video)
        window.isHidden = true
    }
}
