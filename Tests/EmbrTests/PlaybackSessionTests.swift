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
        #expect(session.takePlayer(for: "6784940198") === player)
        #expect(!session.isRunning)
        #expect(!player.isSessionOwned)
    }

    @Test func anotherChannelCannotTakeThePlayer() {
        let session = PlaybackSession.shared
        session.stop()
        let player = makePlayer()
        #expect(session.adopt(player, channel: channel()))
        #expect(session.takePlayer(for: "someone-else") == nil)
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
