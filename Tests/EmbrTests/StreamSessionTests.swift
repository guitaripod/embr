import Combine
import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

/// What a page does when the session of its stream runs out: for a viewer who paused, and for one who is back in a stream
/// that is over by then.
@MainActor
struct StreamSessionTests {
    private final class Player: Rewinding {
        let view = UIView()
        let states = PassthroughSubject<VideoState, Never>()
        let ads = PassthroughSubject<TimeInterval?, Never>()
        private(set) var loads = 0
        private(set) var forgets = 0
        private(set) var isMuted = false
        var outlives = false
        var isStreamGoingOn = false
        var isBehind = false
        var playbackIntended = true

        var statePublisher: AnyPublisher<VideoState, Never> { states.eraseToAnyPublisher() }
        var latencyPublisher: AnyPublisher<TimeInterval?, Never> { Empty().eraseToAnyPublisher() }
        var adBreakPublisher: AnyPublisher<TimeInterval?, Never> { ads.eraseToAnyPublisher() }
        var progressPublisher: AnyPublisher<PlaybackProgress, Never> { Empty().eraseToAnyPublisher() }
        var rewindPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
        var availableQualities: [StreamQuality] { [] }
        var currentQuality: StreamQuality? { nil }
        var reach: RewindReach? { nil }
        var moment: Double? { nil }
        var recording: RunningRecording? { nil }
        var isOnItsWay: Bool { false }
        var placeName: String { "test" }

        func load(_ resolution: PlaybackResolution) { loads += 1 }
        func play() {}
        func pause() {}
        func seek(to seconds: TimeInterval) {}
        func seekToLive() {}
        func setQuality(_ quality: StreamQuality) {}
        func setRate(_ rate: Float) {}
        func setMuted(_ muted: Bool) { isMuted = muted }
        func teardown() {}
        func go(to moment: Double) {}
        func goLive() {}
        func findRecording(of login: String) {}
        func outliveStream() -> Bool { outlives }
        func forgetStream() { forgets += 1 }
    }

    private struct Resolver: PlaybackResolving {
        let error: APIError?
        var pause = Duration.zero

        func resolveLive(channelLogin: String, hyper: HyperPass?) async throws -> PlaybackResolution {
            if let error { throw error }
            if pause > .zero { try await Task.sleep(for: pause) }
            return PlaybackResolution(masterPlaylistURL: URL(string: "https://example.com/master.m3u8")!, qualities: [], expiresAt: nil)
        }

        func resolveVOD(videoID: String) async throws -> PlaybackResolution { throw APIError.notFound }
    }

    private func page(_ player: Player, error: APIError? = nil) async -> VideoViewController {
        let video = VideoViewController(source: .live(login: "lumenfox"), player: player, resolver: Resolver(error: error), active: true)
        video.loadViewIfNeeded()
        await until { player.loads > 0 || video.showingError }
        await settled()
        return video
    }

    /// Long enough for something that must not happen to have happened.
    private func settled() async {
        try? await Task.sleep(for: .milliseconds(120))
    }

    /// Waits for something that must happen, which a busy Mac may take seconds over.
    private func until(_ happens: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(10)
        while !happens(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func aPausedStreamStaysPausedWhenItsSessionRunsOut() async {
        let player = Player(), video = await page(player)
        let before = player.loads
        player.states.send(.playing)
        await settled()
        player.states.send(.paused)
        await settled()
        video.renewSession()
        await settled()
        #expect(player.loads == before)
        player.states.send(.playing)
        await until { player.loads > before }
        #expect(player.loads == before + 1)
        player.states.send(.paused)
        await settled()
        player.states.send(.playing)
        await settled()
        #expect(player.loads == before + 1)
    }

    @Test func aPauseWhileTheNewSessionComesIsKept() async {
        let player = Player(), video = await page(player)
        let before = player.loads
        player.states.send(.playing)
        await settled()
        video.resolver = Resolver(error: nil, pause: .milliseconds(300))
        video.renewSession()
        player.playbackIntended = false
        player.states.send(.paused)
        try? await Task.sleep(for: .milliseconds(600))
        #expect(player.loads == before)
        player.playbackIntended = true
        player.states.send(.playing)
        await until { player.loads > before }
        await settled()
        #expect(player.loads == before + 1)
    }

    @Test func aPlayingStreamTakesItsNewSessionAtOnce() async {
        let player = Player(), video = await page(player)
        let before = player.loads
        player.states.send(.playing)
        await settled()
        video.renewSession()
        await until { player.loads > before }
        #expect(player.loads == before + 1)
    }

    @Test func theRecordingOutlivesTheStream() async {
        let player = Player(), video = await page(player)
        player.states.send(.playing)
        player.isBehind = true
        player.outlives = true
        await settled()
        video.resolver = Resolver(error: .notFound)
        video.renewSession()
        await settled()
        #expect(!video.showingError && player.forgets == 0)
        player.states.send(.ended)
        await until { video.showingError }
        #expect(video.showingError && player.forgets == 1)
    }

    @Test func aPlayerThatLosesItsPlaceIsPutOnAgainWhileTheStreamGoesOn() async {
        let player = Player(), video = await page(player)
        player.states.send(.playing)
        player.isStreamGoingOn = true
        await settled()
        let before = player.loads
        player.states.send(.ended)
        await settled()
        #expect(!video.showingError && player.forgets == 0)
        await until { player.loads > before }
        #expect(player.loads == before + 1)
        player.isStreamGoingOn = false
        player.states.send(.ended)
        await until { video.showingError }
        #expect(video.showingError && player.forgets == 1)
    }

    @Test func aStreamThatEndsInAnAdLeavesNoCoverBehind() async {
        let player = Player(), video = await page(player)
        player.states.send(.playing)
        player.ads.send(20)
        await until { player.isMuted }
        #expect(player.isMuted)
        player.states.send(.ended)
        await until { video.showingError && !player.isMuted }
        #expect(video.showingError && !player.isMuted)
    }

    @Test func aNoticeStandsWithoutTheScrubBar() async {
        let video = VideoViewController(source: .live(login: "lumenfox"), player: DemoVideoPlayer(), active: false)
        video.loadViewIfNeeded()
        video.goBack(to: Date().timeIntervalSince1970 - 120)
        await until { !video.overlay.scrubRow.isHidden && video.overlay.rewind.display != nil }
        #expect(!video.overlay.scrubRow.isHidden && video.overlay.rewind.display != nil)
        video.overlay.showEnded("lumenfox is offline.", symbol: "tv.slash")
        #expect(video.overlay.scrubRow.isHidden && video.overlay.rewind.back.alpha == 0)
        video.goBack(to: Date().timeIntervalSince1970 - 60)
        #expect(video.overlay.scrubRow.isHidden)
        video.overlay.clearError()
        video.goBack(to: Date().timeIntervalSince1970 - 90)
        #expect(!video.overlay.scrubRow.isHidden)
    }

    @Test func aStreamThatIsOverIsForgotten() async {
        let player = Player(), video = await page(player, error: .notFound)
        #expect(video.showingError && player.forgets == 1)
    }
}
