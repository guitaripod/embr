import Combine
import EmbrCore
import Foundation
import MediaPlayer
import Testing
import UIKit

@testable import Embr

/// Several players at once: which of them sounds in a window, and which has the lock screen.
@MainActor
@Suite(.serialized)
struct PlayerTurnsTests {
    private final class Player: VideoPlaying {
        let view = UIView()
        let states = CurrentValueSubject<VideoState, Never>(.idle)
        private(set) var catchesUp = 0
        private(set) var seeks: [TimeInterval] = []

        var statePublisher: AnyPublisher<VideoState, Never> { states.eraseToAnyPublisher() }
        var latencyPublisher: AnyPublisher<TimeInterval?, Never> { Empty().eraseToAnyPublisher() }
        var adBreakPublisher: AnyPublisher<TimeInterval?, Never> { Empty().eraseToAnyPublisher() }
        var progressPublisher: AnyPublisher<PlaybackProgress, Never> { Empty().eraseToAnyPublisher() }
        var availableQualities: [StreamQuality] { [] }
        var currentQuality: StreamQuality? { nil }

        func load(_ resolution: PlaybackResolution) { states.send(.playing) }
        func play() { states.send(.playing) }
        func pause() { states.send(.paused) }
        func seek(to seconds: TimeInterval) { seeks.append(seconds) }
        func seekToLive() { catchesUp += 1 }
        func setQuality(_ quality: StreamQuality) {}
        func setRate(_ rate: Float) {}
        func setMuted(_ muted: Bool) {}
        func teardown() { states.send(.idle) }
    }

    /// What a stream's lookup waits at while it is shut.
    @MainActor
    private final class Door {
        var isOpen = true
    }

    private struct Resolver: PlaybackResolving {
        let door: Door

        func resolveLive(channelLogin: String, hyper: HyperPass?) async throws -> PlaybackResolution { try await resolution() }
        func resolveVOD(videoID: String) async throws -> PlaybackResolution { try await resolution() }

        private func resolution() async throws -> PlaybackResolution {
            while await !door.isOpen { try await Task.sleep(for: .milliseconds(10)) }
            return PlaybackResolution(masterPlaylistURL: URL(string: "https://example.com/master.m3u8")!, qualities: [], expiresAt: nil)
        }
    }

    private struct Screen {
        let video: VideoViewController
        let player: Player
    }

    private let window: UIWindow

    init() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.isHidden = false
    }

    /// A page of `source` that plays, or will once `door` is open, unless it shows only its chat, and has just come on screen.
    private func open(_ source: VideoSource, behind door: Door? = nil, plays: Bool = true) async -> Screen {
        let player = Player()
        let video = VideoViewController(source: source, player: player, resolver: Resolver(door: door ?? Door()), active: plays)
        window.addSubview(video.view)
        await settled()
        PlayerTurns.take(video)
        await settled()
        return Screen(video: video, player: player)
    }

    private func settled() async {
        try? await Task.sleep(for: .milliseconds(120))
    }

    @Test func aLiveStreamStandsStillUnderAPastBroadcast() async {
        let live = await open(.live(login: "lumenfox"))
        #expect(live.player.states.value == .playing)
        let past = await open(.vod(id: "1"))
        #expect(live.video.isHeld && live.player.states.value == .paused)
        #expect(past.player.states.value == .playing)
        past.video.teardownPlayerIfNeeded()
        await settled()
        #expect(!live.video.isHeld && live.player.states.value == .playing)
        #expect(live.player.catchesUp > 0)
        live.video.teardownPlayerIfNeeded()
    }

    @Test func aChannelThatShowsOnlyItsChatHasTheTurnToo() async {
        let past = await open(.vod(id: "1")), channel = await open(.live(login: "lumenfox"), plays: false)
        #expect(past.video.isHeld && past.player.states.value == .paused)
        #expect(channel.player.states.value == .idle)
        channel.video.teardownPlayerIfNeeded()
        await settled()
        #expect(past.player.states.value == .playing)
        past.video.teardownPlayerIfNeeded()
    }

    @Test func whatTheViewerPausedStaysPaused() async {
        let live = await open(.live(login: "lumenfox"))
        live.player.pause()
        await settled()
        let past = await open(.vod(id: "1"))
        #expect(!live.video.isHeld)
        past.video.teardownPlayerIfNeeded()
        await settled()
        #expect(live.player.states.value == .paused)
        live.video.teardownPlayerIfNeeded()
    }

    @Test func thePageTheViewerComesBackToSounds() async {
        let past = await open(.vod(id: "1")), channel = await open(.live(login: "lumenfox"))
        #expect(past.player.states.value == .paused)
        PlayerTurns.take(past.video)
        await settled()
        #expect(past.player.states.value == .playing && channel.player.states.value == .paused)
        for screen in [past, channel] { screen.video.teardownPlayerIfNeeded() }
    }

    @Test func onlyTheOneBeforeGoesOn() async {
        let first = await open(.live(login: "lumenfox")), second = await open(.live(login: "paperlantern")), third = await open(.vod(id: "1"))
        third.video.teardownPlayerIfNeeded()
        await settled()
        #expect(first.player.states.value == .paused && second.player.states.value == .playing)
        second.video.teardownPlayerIfNeeded()
        await settled()
        #expect(first.player.states.value == .playing)
        first.video.teardownPlayerIfNeeded()
    }

    @Test func theOneTheViewerHasPlayTakesItsTurn() async {
        let live = await open(.live(login: "lumenfox")), past = await open(.vod(id: "1"))
        live.video.togglePlayPause()
        await settled()
        #expect(live.player.states.value == .playing && past.player.states.value == .paused && past.video.isHeld)
        past.video.togglePlayPause()
        await settled()
        #expect(past.player.states.value == .playing && live.player.states.value == .paused && live.video.isHeld)
        for screen in [past, live] { screen.video.teardownPlayerIfNeeded() }
    }

    @Test func soDoesOneItsViewerHadPaused() async {
        let live = await open(.live(login: "lumenfox"))
        live.video.togglePlayPause()
        await settled()
        let past = await open(.vod(id: "1"))
        #expect(!live.video.isHeld && past.player.states.value == .playing)
        live.video.togglePlayPause()
        await settled()
        #expect(live.player.states.value == .playing && past.player.states.value == .paused)
        live.video.teardownPlayerIfNeeded()
        await settled()
        #expect(past.player.states.value == .playing)
        past.video.teardownPlayerIfNeeded()
    }

    @Test func aStreamStillOnItsWayStandsStillToo() async {
        let door = Door()
        door.isOpen = false
        let live = await open(.live(login: "lumenfox"), behind: door), past = await open(.vod(id: "1"))
        door.isOpen = true
        await settled()
        #expect(live.video.isHeld && live.player.states.value != .playing && past.player.states.value == .playing)
        past.video.teardownPlayerIfNeeded()
        await settled()
        #expect(live.player.states.value == .playing)
        live.video.teardownPlayerIfNeeded()
    }

    @Test func theFloatingBarsPlayerWaitsItsTurnAndAPagesNeverDoes() async {
        let live = await open(.live(login: "lumenfox")), past = await open(.vod(id: "1"))
        live.video.setMiniPlayerMode(true)
        live.video.beginSessionOwnership()
        live.video.viewDidAppear(false)
        await settled()
        #expect(live.video.isHeld && past.player.states.value == .playing)
        live.video.setMiniPlayerMode(false)
        live.video.endSessionOwnership()
        live.video.viewDidAppear(false)
        await settled()
        #expect(live.player.states.value == .playing && past.video.isHeld)
        for screen in [past, live] { screen.video.teardownPlayerIfNeeded() }
    }

    @Test func aHeldStreamKeepsItsSessionsClockAndCanFloat() async {
        let live = await open(.live(login: "lumenfox")), past = await open(.vod(id: "1"))
        #expect(live.video.isHeld && live.video.refreshWork != nil && live.video.canHandOff)
        live.video.setStreamActive(false)
        #expect(!live.video.canHandOff)
        for screen in [past, live] { screen.video.teardownPlayerIfNeeded() }
        #expect(live.video.refreshWork == nil)
    }

    @Test func whatSoundsUnderANoticeIsPausedFirst() async {
        let live = await open(.live(login: "lumenfox"))
        live.video.overlay.showEnded("lumenfox is offline.", symbol: "tv.slash")
        live.video.togglePlayPause()
        await settled()
        #expect(live.player.states.value == .paused && live.video.overlay.isShowingNotice)
        live.video.togglePlayPause()
        await settled()
        #expect(live.player.states.value == .playing && !live.video.overlay.isShowingNotice)
        live.video.teardownPlayerIfNeeded()
    }

    @Test func aPastBroadcastThatIsOverStartsAgainFromTheLockScreen() async {
        let past = await open(.vod(id: "1"))
        past.player.states.send(.ended)
        await settled()
        NowPlayingCoordinator.pressed(.play)
        await settled()
        #expect(past.player.seeks == [0] && past.player.states.value == .playing)
        past.video.teardownPlayerIfNeeded()
    }

    @Test func aStreamTurnedOffMeanwhileStaysOff() async {
        let live = await open(.live(login: "lumenfox")), past = await open(.vod(id: "1"))
        live.video.setStreamActive(false)
        past.video.teardownPlayerIfNeeded()
        await settled()
        #expect(live.player.states.value == .paused && !live.video.streamActive)
        live.video.teardownPlayerIfNeeded()
    }
}

/// Who has the lock screen, and hears its buttons.
@MainActor
@Suite(.serialized)
struct NowPlayingCoordinatorTests {
    @MainActor
    private final class Listener {
        let coordinator = NowPlayingCoordinator()
        private(set) var heard: [String] = []

        func begin(_ title: String) {
            coordinator.register { [weak self] button in self?.heard.append(String(describing: button)) }
            tell(title, isOn: true)
        }

        func tell(_ title: String, isOn: Bool) {
            coordinator.update(title: title, artist: nil, isLive: true, elapsed: 0, duration: 0, isOn: isOn, isPlaying: isOn, rate: 1, artwork: nil)
        }
    }

    private var title: String? { MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String }
    private var skips: [Bool] {
        [MPRemoteCommandCenter.shared().skipBackwardCommand.isEnabled, MPRemoteCommandCenter.shared().skipForwardCommand.isEnabled]
    }

    @Test func theLastToBeginHasTheLockScreenToItself() {
        let live = Listener(), past = Listener()
        live.begin("Live")
        live.coordinator.offerSkips(back: true, forward: false)
        #expect(title == "Live" && skips == [true, false])
        past.begin("Past")
        past.coordinator.offerSkips(back: true, forward: true)
        live.tell("Live, renamed", isOn: true)
        live.coordinator.offerSkips(back: false, forward: false)
        #expect(title == "Past" && skips == [true, true])
        NowPlayingCoordinator.pressed(.pause)
        #expect(live.heard.isEmpty && past.heard == ["pause"])
        past.coordinator.clear()
        #expect(title == "Live, renamed" && skips == [false, false])
        NowPlayingCoordinator.pressed(.skip(forward: false))
        #expect(live.heard == ["skip(forward: false)"] && past.heard == ["pause"])
        live.coordinator.clear()
        #expect(title == nil)
    }

    @Test func theOneThatGoesOnTakesItBack() {
        let live = Listener(), past = Listener()
        live.begin("Live")
        past.begin("Past")
        past.tell("Past", isOn: false)
        live.tell("Live", isOn: true)
        #expect(title == "Past")
        live.tell("Live", isOn: false)
        live.tell("Live", isOn: true)
        #expect(title == "Live")
        past.coordinator.clear()
        #expect(title == "Live")
        live.coordinator.clear()
    }

    @Test func aPageThatNeverPlayedShowsNothing() {
        let live = Listener(), idle = Listener()
        idle.tell("Offline", isOn: false)
        #expect(title == nil)
        live.begin("Live")
        idle.tell("Offline", isOn: true)
        idle.coordinator.clear()
        #expect(title == "Live")
        live.coordinator.clear()
    }
}
