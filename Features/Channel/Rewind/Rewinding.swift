import Combine
import EmbrCore
import Foundation

/// A player that can go back in a live stream. Moments are seconds on the stream's own clock.
@MainActor
protocol Rewinding: VideoPlaying {
    /// How far the stream can be gone back in; nil where it cannot, which is on a TV and through the worker.
    var reach: RewindReach? { get }
    /// The moment on the picture, or the one it is on its way to.
    var moment: Double? { get }
    /// The recording Twitch is writing of the stream, once found.
    var recording: RunningRecording? { get }
    /// The same with its playlists, for whoever reads it beside the picture.
    var openRecording: OpenRecording? { get }
    /// The moment the recording begins at.
    var recordingStart: Double? { get }
    /// Whether the picture comes from the recording, which has what was said under the live stream's ads.
    var playsRecording: Bool { get }
    /// The last minutes of the stream's sound.
    var sounds: SoundTape? { get }
    /// Whether the picture is back in the stream instead of at its end.
    var isBehind: Bool { get }
    /// Whether Twitch was still writing the stream a moment ago, so a player that says it came to the end has only lost
    /// its place.
    var isStreamGoingOn: Bool { get }
    /// Sends when the picture goes back, moves within what was and comes back to live.
    var rewindPublisher: AnyPublisher<Void, Never> { get }

    func go(to moment: Double)
    func goLive()
    /// Looks for the recording Twitch is writing of `login`'s stream, unless it is known or was looked for just now.
    func findRecording(of login: String)
    /// The stream is over while its viewer is still back in it. What they watch plays on to its end, and a picture that had
    /// failed is put on again from the recording. False when there is nothing more to play.
    func outliveStream() -> Bool
    /// Lets go of the stream that ended: one that starts after it on this page has a recording of its own.
    func forgetStream()

    #if DEBUG
    /// Whether the picture has not reached the moment it was last sent to.
    var isOnItsWay: Bool { get }
    /// What the picture plays from, for the log.
    var placeName: String { get }
    #endif
}

extension Rewinding {
    var openRecording: OpenRecording? { nil }
    var recordingStart: Double? { recording?.zero }
    var playsRecording: Bool { false }
    var sounds: SoundTape? { nil }
    var isStreamGoingOn: Bool { false }
    func outliveStream() -> Bool { false }
    func forgetStream() {}
}

/// What `HLSVideoPlayer` keeps for going back.
@MainActor
final class RewindState {
    let deck = TapeDeck()
    let changes = PassthroughSubject<Void, Never>()
    var place: RewindReach.Place = .live {
        didSet { deck.setPlaying(place == .tape) }
    }
    /// The moment the viewer asked for, until the picture is there.
    var target: Double?
    /// The seek by which the item is on its way to `target`, nil while it is on none of its own.
    var seek: Int?
    private var seeks = 0
    /// The last moment that was on the picture while it was back.
    var lastMoment: Double?
    /// How far behind the broadcast the live picture plays, as last measured.
    var liveLatency = 10.0
    var recording: OpenRecording?
    var askedAt = Date.distantPast
    /// The moment the recording was put on again at after the stream was over.
    var rescuedAt: Double?
    var isReading = false
    /// Whether a new session is on its way while the picture is back in the stream, whose addresses live starts at.
    var isRenewing = false
    /// The quality the tape was in before its viewer went over to sound alone.
    var pictureQuality: String?
    /// When the viewer paused, for how long the tape is read on without a picture.
    var pausedAt: Date?
    /// The loader behind the item that plays, which AVFoundation does not hold on to.
    var loader: AnyObject?

    /// A new seek, which takes the place of the one before it.
    func beginSeek() -> Int {
        seeks += 1
        seek = seeks
        return seeks
    }

    /// Takes in that `ended` came to its end, finished or not. False when another has taken its place, as when a viewer goes
    /// back to the same sentence twice: the one they asked for last is still on its way then.
    func endSeek(_ ended: Int) -> Bool {
        guard seek == ended else { return false }
        seek = nil
        return true
    }

    func leave() {
        place = .live
        target = nil
        seek = nil
        lastMoment = nil
        loader = nil
    }
}
