import UIKit
import Combine
import EmbrCore

enum VideoState: Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case buffering
    case ended
    case error(String)

    /// Whether the player is to play, even while it still loads or waits for data.
    var isOn: Bool {
        switch self {
        case .loading, .playing, .buffering: true
        case .idle, .paused, .ended, .error: false
        }
    }
}

struct PlaybackProgress: Equatable, Sendable {
    var current: TimeInterval
    var duration: TimeInterval
    var isLive: Bool

    static let empty = PlaybackProgress(current: 0, duration: 0, isLive: true)

    var isSeekable: Bool { !isLive && duration.isFinite && duration > 0 }
}

@MainActor
protocol VideoPlaying: AnyObject {
    var view: UIView { get }
    var statePublisher: AnyPublisher<VideoState, Never> { get }
    var availableQualities: [StreamQuality] { get }
    var currentQuality: StreamQuality? { get }
    var latencyPublisher: AnyPublisher<TimeInterval?, Never> { get }
    var adBreakPublisher: AnyPublisher<TimeInterval?, Never> { get }
    var progressPublisher: AnyPublisher<PlaybackProgress, Never> { get }
    /// Whether the player has a frame of its own on screen, so a picture standing in for the stream can step aside.
    var pictureReadyPublisher: AnyPublisher<Bool, Never> { get }
    /// Whether the player was last asked to play, not to stand still, whatever it can do about it now.
    var playbackIntended: Bool { get }

    func load(_ resolution: PlaybackResolution)
    func play()
    func pause()
    func seek(to seconds: TimeInterval)
    func seekToLive()
    func setQuality(_ quality: StreamQuality)
    func setRate(_ rate: Float)
    func setMuted(_ muted: Bool)
    func teardown()
}

extension VideoPlaying {
    /// A player that draws itself, as Twitch's embed does, is never covered.
    var pictureReadyPublisher: AnyPublisher<Bool, Never> { Just(true).eraseToAnyPublisher() }
    var playbackIntended: Bool { true }
}
