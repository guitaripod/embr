import Combine
import EmbrCore
import Testing
import UIKit

@testable import Embr

@MainActor
final class MuteRecordingPlayer: VideoPlaying {
    let view = UIView()

    private let stateSubject = PassthroughSubject<VideoState, Never>()
    private let latencySubject = PassthroughSubject<TimeInterval?, Never>()
    private let adBreakSubject = PassthroughSubject<TimeInterval?, Never>()
    private let progressSubject = PassthroughSubject<PlaybackProgress, Never>()

    private(set) var muteValues: [Bool] = []

    var statePublisher: AnyPublisher<VideoState, Never> { stateSubject.eraseToAnyPublisher() }
    var latencyPublisher: AnyPublisher<TimeInterval?, Never> { latencySubject.eraseToAnyPublisher() }
    var adBreakPublisher: AnyPublisher<TimeInterval?, Never> { adBreakSubject.eraseToAnyPublisher() }
    var progressPublisher: AnyPublisher<PlaybackProgress, Never> { progressSubject.eraseToAnyPublisher() }
    var availableQualities: [StreamQuality] { [] }
    var currentQuality: StreamQuality? { nil }

    func load(_ resolution: PlaybackResolution) {}
    func play() {}
    func pause() {}
    func seek(to seconds: TimeInterval) {}
    func seekToLive() {}
    func setQuality(_ quality: StreamQuality) {}
    func setRate(_ rate: Float) {}
    func setMuted(_ muted: Bool) { muteValues.append(muted) }
    func teardown() {}
}

@MainActor
@Suite struct VideoMuteSuppressionTests {
    private func makeVideo() -> (VideoViewController, MuteRecordingPlayer) {
        let player = MuteRecordingPlayer()
        let video = VideoViewController(source: .live(login: "lumenfox"), player: player, active: false)
        return (video, player)
    }

    @Test func clipsSilenceTheStreamAndGiveTheSoundBack() {
        let (video, player) = makeVideo()
        video.setSuppressedMute(true)
        #expect(player.muteValues == [true])
        video.setSuppressedMute(false)
        #expect(player.muteValues == [true, false])
    }

    @Test func theViewersOwnMuteOutlivesTheClips() {
        let (video, player) = makeVideo()
        video.toggleMute()
        video.setSuppressedMute(true)
        video.setSuppressedMute(false)
        #expect(video.isMuted)
        #expect(player.muteValues == [true, true, true])
    }

    @Test func unmutingWhileClipsPlayLeavesTheStreamQuiet() {
        let (video, player) = makeVideo()
        video.toggleMute()
        video.setSuppressedMute(true)
        video.toggleMute()
        #expect(!video.isMuted)
        #expect(player.muteValues == [true, true, true])
    }
}
