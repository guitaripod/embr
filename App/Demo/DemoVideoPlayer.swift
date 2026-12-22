#if DEBUG
import UIKit
import Combine
import EmbrCore

/// Stands in for the video player in invented channels: the simulator cannot decode a live stream
/// and there is none to decode, so the picture is a procedural frame and playback is always on.
@MainActor
final class DemoVideoPlayer: VideoPlaying, Rewinding {
    var view: UIView { imageView }
    var statePublisher: AnyPublisher<VideoState, Never> { stateSubject.eraseToAnyPublisher() }
    var latencyPublisher: AnyPublisher<TimeInterval?, Never> { Just(2.4).eraseToAnyPublisher() }
    var adBreakPublisher: AnyPublisher<TimeInterval?, Never> { Just(nil).eraseToAnyPublisher() }
    var progressPublisher: AnyPublisher<PlaybackProgress, Never> { progressSubject.eraseToAnyPublisher() }

    private(set) var availableQualities: [StreamQuality] = []
    private(set) var currentQuality: StreamQuality?

    private let imageView = UIImageView()
    private let stateSubject = CurrentValueSubject<VideoState, Never>(.idle)
    var pictureReadyPublisher: AnyPublisher<Bool, Never> { readySubject.eraseToAnyPublisher() }

    private let readySubject = CurrentValueSubject<Bool, Never>(false)
    private let progressSubject = CurrentValueSubject<PlaybackProgress, Never>(.empty)
    private let rewindSubject = PassthroughSubject<Void, Never>()
    /// How far the picture is behind the wall clock, which is the invented stream's own.
    private var behindNow: TimeInterval = 0
    private var pausedAt: Date?
    private(set) var isBehind = false
    private var recordingClock: AnyCancellable?

    init() {
        imageView.backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
    }

    /// `SHOT_STREAMDELAY=<seconds>` keeps the stream loading that long, as a real one does before its first frame.
    func load(_ resolution: PlaybackResolution) {
        guard let delay = ScreenshotRouter.option("StreamDelay").flatMap(Double.init) else {
            start(resolution)
            return
        }
        stateSubject.send(.loading)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.start(resolution) }
    }

    private func start(_ resolution: PlaybackResolution) {
        let parts = resolution.masterPlaylistURL.pathComponents.filter { $0 != "/" }
        let isVOD = parts.contains("vod") || parts.contains("clips")
        let key = Self.pictureKey(from: parts)
        imageView.image = DemoArt.stream(key: key, size: CGSize(width: 1280, height: 720), facecam: true)
        availableQualities = ["1080p60", "720p60", "480p", "360p"].compactMap { name in
            URL(string: "https://\(DemoWorld.host)/hls/\(key)/\(name).m3u8").map { StreamQuality(name: name, url: $0) }
        }
        if isVOD {
            playRecording(from: TimeInterval(DemoWorld.pastPosition))
        }
        stateSubject.send(.playing)
        readySubject.send(true)
    }

    /// A past broadcast stands still, except while its subtitles are posed: their lines need a picture that moves.
    private func playRecording(from position: TimeInterval) {
        let began = Date()
        let place = { PlaybackProgress(current: position + Date().timeIntervalSince(began), duration: 13272, isLive: false) }
        progressSubject.send(PlaybackProgress(current: position, duration: 13272, isLive: false))
        guard ScreenshotRouter.option("Subtitles") != nil else { return }
        recordingClock = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect().sink { [progressSubject] _ in progressSubject.send(place()) }
    }

    private static func pictureKey(from parts: [String]) -> String {
        guard let last = parts.dropLast().last else { return DemoWorld.channels[0].login }
        let pieces = last.split(separator: "-").map(String.init)
        if parts.contains("vod") || parts.contains("clips"), pieces.count >= 3 { return pieces[1] + pieces[2] }
        return last
    }

    func play() {
        if let pausedAt { behindNow += Date().timeIntervalSince(pausedAt) }
        pausedAt = nil
        stateSubject.send(.playing)
    }

    func pause() {
        pausedAt = pausedAt ?? Date()
        stateSubject.send(.paused)
    }

    func seek(to seconds: TimeInterval) {}
    func seekToLive() { goLive() }
    var rewindPublisher: AnyPublisher<Void, Never> { rewindSubject.eraseToAnyPublisher() }
    var moment: Double? { (pausedAt ?? Date()).timeIntervalSince1970 - behindNow }

    let recording: RunningRecording? = RunningRecording(id: "demo", createdAt: Date().addingTimeInterval(-9000))

    /// Every invented stream keeps recordings and began two and a half hours ago.
    var reach: RewindReach? {
        let now = Date().timeIntervalSince1970
        return RewindReach(now: now, latency: 0, tape: now - 270 ... now - 1, recording: now - 9000)
    }

    func go(to moment: Double) {
        guard let stop = reach?.stop(at: moment, from: .tape), stop.place != .live else { return goLive() }
        isBehind = true
        behindNow = (pausedAt ?? Date()).timeIntervalSince1970 - stop.moment
        rewindSubject.send()
    }

    func goLive() {
        isBehind = false
        behindNow = 0
        rewindSubject.send()
    }

    func findRecording(of login: String) {}
    var isOnItsWay: Bool { false }
    var placeName: String { isBehind ? "demo" : "live" }

    func setQuality(_ quality: StreamQuality) { currentQuality = quality }
    func setRate(_ rate: Float) {}
    func setMuted(_ muted: Bool) {}
    func teardown() {}
}
#endif
