import Combine
import Testing
import UIKit

@testable import Embr

@MainActor
@Suite struct PlaybackSessionTests {
    private func makePlayer(active: Bool = true) -> VideoViewController {
        VideoViewController(
            source: .live(login: "lumenfox"),
            player: DemoVideoPlayer(),
            active: active
        )
    }

    private func channel(id: String = "6784940198") -> PlaybackSession.Channel {
        PlaybackSession.Channel(
            id: id,
            login: "lumenfox",
            name: "LumenFox",
            title: "Glass Foundry",
            avatar: nil
        )
    }

    @Test func aStreamLeavingItsPageTakesTheFloatAndThePageGetsItBack() {
        let session = PlaybackSession.shared
        session.stop()
        let player = makePlayer()
        #expect(session.adopt(player, channel: channel()))
        #expect(session.isRunning)
        #expect(session.channel?.name == "LumenFox")
        #expect(session.take(for: "6784940198")?.player === player)
        #expect(!session.isRunning)
        #expect(!player.isMiniPlayer)
        #expect(player.isSessionOwned)
        player.endSessionOwnership()
        player.teardownPlayerIfNeeded()
    }

    /// The farewell of the view in the bar can reach the player after the page has taken it.
    @Test func aLateFarewellFromTheBarDoesNotEndAStreamItsPageTook() {
        let session = PlaybackSession.shared
        session.stop()
        let player = makePlayer()
        #expect(session.adopt(player, channel: channel()))
        #expect(session.take(for: "6784940198")?.player === player)
        player.viewDidDisappear(false)
        #expect(!player.didTeardownPlayer)
        player.endSessionOwnership()
        player.teardownPlayerIfNeeded()
    }

    @Test func theChatGoesAlongWithTheStreamAndComesBackWithIt() {
        let session = PlaybackSession.shared
        session.stop()
        let player = makePlayer(), room = channel()
        let chat = PlaybackSession.Chat(model: .live(in: room.info, viewer: nil), viewer: nil)
        #expect(session.adopt(player, channel: room, chat: chat))
        #expect(session.chat?.model === chat.model)
        #expect(session.take(for: room.id)?.chat?.model === chat.model)
        #expect(session.chat == nil)
        player.endSessionOwnership()
        player.teardownPlayerIfNeeded()
    }

    /// The chat a page opened while the finger was already on its way out goes along too.
    @Test func theChatThatCameUnderTheFingerGoesAlong() {
        let session = PlaybackSession.shared
        session.stop()
        let player = makePlayer(), room = channel()
        let chat = PlaybackSession.Chat(model: .live(in: room.info, viewer: nil), viewer: nil)
        #expect(session.adopt(player, channel: room, underFinger: true))
        #expect(session.isUnderFinger && session.chat == nil)
        session.arrive(with: chat)
        #expect(!session.isUnderFinger && session.chat?.model === chat.model)
        session.arrive(with: nil)
        #expect(session.chat?.model === chat.model)
        session.stop()
        #expect(player.didTeardownPlayer)
    }

    @Test func anotherChannelCannotTakeThePlayer() {
        let session = PlaybackSession.shared
        session.stop()
        let player = makePlayer()
        #expect(session.adopt(player, channel: channel()))
        #expect(session.take(for: "someone-else") == nil)
        #expect(session.isRunning)
        session.stop()
    }

    @Test func closingTheBarTearsThePlayerDown() {
        let session = PlaybackSession.shared
        session.stop()
        let player = makePlayer()
        #expect(session.adopt(player, channel: channel()))
        session.stop()
        #expect(!session.isRunning)
        #expect(player.didTeardownPlayer)
    }

    @Test func aStreamThatNeverStartedIsNotCarriedOut() {
        let session = PlaybackSession.shared
        session.stop()
        let idle = makePlayer(active: false)
        #expect(!session.adopt(idle, channel: channel()))
        #expect(!session.isRunning)
    }

    @Test func theSessionHandsBackTheChannelInfoTheBarShowed() {
        let session = PlaybackSession.shared
        session.stop()
        let player = makePlayer()
        #expect(session.adopt(player, channel: channel()))
        session.update(title: "New title")
        let info = session.channel?.info
        #expect(info?.id == "6784940198")
        #expect(info?.broadcasterLogin == "lumenfox")
        #expect(info?.title == "New title")
        #expect(info?.isLive == true)
        session.stop()
    }

    @Test func clipsSuppressionIsAnnouncedEvenWithNoFloatingPlayer() {
        let session = PlaybackSession.shared
        session.stop()
        session.setSuppressed(false)
        let received = LockedBox<[Bool]>([])
        let token = session.suppression.sink { received.value.append($0) }
        session.setSuppressed(true)
        session.setSuppressed(true)
        session.setSuppressed(false)
        session.setSuppressed(false)
        token.cancel()
        #expect(received.value == [true, false])
        #expect(!session.isSuppressedForClips)
    }
}
