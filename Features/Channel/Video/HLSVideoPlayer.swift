import AVKit
import AVFoundation
import Combine
import UIKit
import EmbrCore
import MidgarCore
import os

@MainActor
final class HLSVideoPlayer: NSObject, VideoPlaying {

    var view: UIView { playerView }

    var statePublisher: AnyPublisher<VideoState, Never> { stateSubject.eraseToAnyPublisher() }
    var latencyPublisher: AnyPublisher<TimeInterval?, Never> { latencySubject.eraseToAnyPublisher() }
    var adBreakPublisher: AnyPublisher<TimeInterval?, Never> { adBreakSubject.eraseToAnyPublisher() }
    var progressPublisher: AnyPublisher<PlaybackProgress, Never> { progressSubject.eraseToAnyPublisher() }
    /// The layer says when its first frame is ready, which comes after the player reports that it plays.
    var pictureReadyPublisher: AnyPublisher<Bool, Never> {
        playerView.playerLayer.publisher(for: \.isReadyForDisplay, options: [.initial, .new]).eraseToAnyPublisher()
    }
    /// The TV playing the stream while AirPlay or a mirrored or wired display has the picture; nil while it plays here.
    var externalRoutePublisher: AnyPublisher<ExternalRoute?, Never> { externalRouteSubject.eraseToAnyPublisher() }
    /// Whether the audio goes to an AirPlay receiver or a wired display, which Hyper's on-device playlists cannot be
    /// handed to; the page plays standard while it does.
    var tvRoutePublisher: AnyPublisher<Bool, Never> { tvRouteSubject.removeDuplicates().eraseToAnyPublisher() }
    var routesToTV: Bool { tvRouteSubject.value }

    var availableQualities: [StreamQuality] = [] {
        didSet { rewind.deck.learn(availableQualities) }
    }
    private(set) var currentQuality: StreamQuality? {
        didSet { currentItem?.preferredMaximumResolution = maximumResolution }
    }

    /// The player itself, for `AVPlayerViewController` on Apple TV, which draws the video and the transport controls.
    var avPlayer: AVPlayer { player }

    /// Runs on every item this player creates (a load, a quality swap, a restore), so the Apple TV player can give each
    /// one its title and artwork for the info panel.
    var itemConfigurator: ((AVPlayerItem) -> Void)?

    /// Hyper Low Latency: plays one variant's media playlist instead of the master, because AVPlayer's adaptive
    /// switching reads Hyper's still-growing segments as a slow network and stalls. Auto then means
    /// `LiveLatency.hyperQuality`, and picking a quality swaps variants instead of capping the master's bitrate.
    /// Set before `load(_:)`.
    var pinsVariant = false

    /// A live stream reads Twitch's playlists on the device through `TwitchPlaylistLoader` instead of the worker's proxy,
    /// so a viewer costs the worker one resolve per stream instead of a playlist reload every two seconds. The worker's
    /// proxy still serves VODs, a TV route (a custom-scheme playlist cannot be handed to one) and a network where
    /// Twitch's playlists cannot be read. Set before `load(_:)`.
    var readsTwitchDirectly = false

    let rewind = RewindState()
    /// Where the page writes the subtitles the player draws by itself, on a device that can write them.
    let captions = ListeningLanguages.isOffered ? CaptionFeed() : nil
    let playerView = PlayerView()
    let player = AVPlayer()
    private let stateSubject = CurrentValueSubject<VideoState, Never>(.idle)
    private let latencySubject = CurrentValueSubject<TimeInterval?, Never>(nil)
    private let adBreakSubject = CurrentValueSubject<TimeInterval?, Never>(nil)
    private let progressSubject = CurrentValueSubject<PlaybackProgress, Never>(.empty)
    private let externalRouteSubject = CurrentValueSubject<ExternalRoute?, Never>(nil)
    private let tvRouteSubject = CurrentValueSubject<Bool, Never>(HLSVideoPlayer.externalOutputName() != nil)
    private var externalPlaybackObservation: NSKeyValueObservation?
    /// Keeps a live picture as far behind live as its subtitles need it.
    var pace = LivePace()
    var clock = PictureClock()
    /// How far from the end of a live playlist the picture plays when nothing asks for more.
    private(set) var ownOffset: TimeInterval = 6

    private let metadataCollector = AVPlayerItemMetadataCollector()
    private var adRanges: [AdRange] = []
    private var adTimeObserver: Any?

    private(set) var currentItem: AVPlayerItem?
    var resolution: PlaybackResolution?
    private var observers: [NSKeyValueObservation] = []
    private var notificationObservers: [NSObjectProtocol] = []
    private var latencyTimer: Timer?
    private var pictureInPictureController: AVPictureInPictureController?
    private var isPictureInPictureSuspended = false
    /// The stream together with its chat, for a page that has one to float with.
    var floating: FloatingPicture?
    private var isCappedForWindow = false
    private weak var storedPictureInPictureDelegate: AVPictureInPictureControllerDelegate?
    private var isMuted = false
    private var preferredQualityName: String?
    private var pendingResume: PendingResume?
    private(set) var playbackIntended = false {
        didSet { rewind.pausedAt = playbackIntended ? nil : rewind.pausedAt ?? Date() }
    }
    private var liveLatencyConfigured = false
    private(set) var playlistLoader: TwitchPlaylistLoader?
    /// Whether the loading or playing standard stream reads Twitch's playlists on the device.
    var playsDirect = false
    /// Twitch's master and its text while a standard stream plays it on the device, so coming back from audio only
    /// plays the same session's variants instead of reading usher again.
    var directMaster: (url: URL, text: String)?
    /// Direct standard streams that failed in a row before they were ready to play.
    private var directFailures = 0
    /// After this many direct failures in a row the page reads the worker's proxy, for a network that reaches Twitch's
    /// segments but not its playlists.
    private static let directFailureLimit = 2
    /// The variant Hyper plays, for starting it again when the viewer goes back to live.
    var pinnedQuality: StreamQuality?
    private var latencySamples = 0
    var loadGeneration = 0
    private var appliedAudioOptions: AVAudioSession.CategoryOptions?
    private(set) var isAudioOnly = false
    private var audioOnlyRequested = false
    private var appliedAudioOnlyName: String?
    private var qualityBeforeAudioOnly: StreamQuality?
    private var wasAutoBeforeAudioOnly = false
    private(set) var heatCap = PlaybackHeatCap.current()

    private enum PendingResume {
        case time(CMTime)
        case liveEdge
    }

    override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        playerView.player = player
        metadataCollector.setDelegate(self, queue: .main)
        observeAudioSession()
        observeDeviceHeat()
        observeExternalPlayback()
        configurePictureInPicture()
    }

    private var audioObservers: [NSObjectProtocol] = []

    private func observeAudioSession() {
        let center = NotificationCenter.default
        audioObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsValue = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated { self?.handleInterruption(typeValue: typeValue, optionsValue: optionsValue) }
        })
        audioObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reasonValue = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated { self?.handleRouteChange(reasonValue: reasonValue) }
        })
    }

    /// Follows the device's temperature and Low Power Mode, which arrive on any thread.
    private func observeDeviceHeat() {
        let center = NotificationCenter.default
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            audioObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyHeatCap() }
            })
        }
    }

    /// Caps Auto at the resolution the device's heat or power allows, and lifts the cap once it has cooled.
    private func applyHeatCap() {
        let cap = PlaybackHeatCap.current()
        guard cap != heatCap else { return }
        heatCap = cap
        if let item = currentItem { item.preferredMaximumResolution = maximumResolution }
        MidgarLog.info("HLS heat cap \(cap.label) thermal=\(ProcessInfo.processInfo.thermalState.rawValue) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled)", category: .playback)
    }

    /// The largest picture AVPlayer may pick: the heat cap under Auto, nothing for a quality the viewer chose or
    /// Hyper's pinned variant.
    private var maximumResolution: CGSize {
        guard currentQuality == nil, !pinsVariant else { return .zero }
        let cap = heatCap.maximumResolution
        return isCappedForWindow && cap == .zero ? Self.windowResolution : cap
    }

    /// A small window shows no more than this, and a player without a layer of its own would take the most there is.
    private static let windowResolution = CGSize(width: 1280, height: 720)

    func capForWindow(_ isSmall: Bool) {
        guard isSmall != isCappedForWindow else { return }
        isCappedForWindow = isSmall
        currentItem?.preferredMaximumResolution = maximumResolution
    }

    private func handleInterruption(typeValue: UInt?, optionsValue: UInt?) {
        guard let typeValue, let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        switch type {
        case .began:
            player.pause()
        case .ended:
            if let optionsValue, AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume),
               playbackIntended {
                try? HLSAudioSessionGate.activate { try AVAudioSession.sharedInstance().setActive(true) }
                player.play()
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonValue: UInt?) {
        tvRouteSubject.send(Self.externalOutputName() != nil)
        reflectExternalPlayback()
        guard let reasonValue,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue),
              reason == .oldDeviceUnavailable else { return }
        playbackIntended = false
        player.pause()
    }

    /// A mirrored or wired display gets the stream full screen through external playback instead of a copy of the phone,
    /// and the page learns whenever a TV takes the picture or gives it back.
    private func observeExternalPlayback() {
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        externalPlaybackObservation = player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.reflectExternalPlayback() }
        }
    }

    /// Publishes which screen has the picture, named after the AirPlay receiver or display the audio route goes to.
    /// Picture in picture cannot start from a picture a TV is showing, so it does not try to when the app leaves.
    private func reflectExternalPlayback() {
        let route = player.isExternalPlaybackActive ? ExternalRoute(deviceName: Self.externalOutputName()) : nil
        guard route != externalRouteSubject.value else { return }
        pictureInPictureController?.canStartPictureInPictureAutomaticallyFromInline = route == nil
        externalRouteSubject.send(route)
        MidgarLog.info("HLS external playback \(route == nil ? "ended" : "on \(route?.deviceName ?? "an unnamed screen")")", category: .playback)
    }

    private static func externalOutputName() -> String? {
        let external: [AVAudioSession.Port] = [.airPlay, .HDMI]
        return AVAudioSession.sharedInstance().currentRoute.outputs.first { external.contains($0.portType) }?.portName
    }

    /// Jumps to the live edge, except during a stitched ad: its playlist is the ad alone until the worker can list the
    /// content after it, and a jump to that edge leaves the player waiting on segments the next playlist no longer has.
    /// The ad's end seeks to live itself. Hyper starts its variant again instead of seeking: a fresh start lands about
    /// 3 seconds behind the streamer, while AVPlayer's seekable end sits about 6 behind and a seek to its live offset
    /// about 4.5.
    func seekToLive() {
        guard !isBehind else { return goLive() }
        guard adBreakSubject.value == nil else { return }
        if pinsVariant, let pinned = pinnedQuality {
            swapVariant(to: pinned)
            return
        }
        guard let item = currentItem,
              let range = item.seekableTimeRanges.last?.timeRangeValue,
              range.duration.seconds > 0 else { return }
        jump(to: range.end - CMTime(seconds: min(placeBeforeEnd(), range.duration.seconds), preferredTimescale: 600))
    }

    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0 else { return }
        jump(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    func setRate(_ rate: Float) {
        pace.speed = Double(rate)
        easeOff()
        applyRate()
    }

    /// Plays at the viewer's speed, and a live picture a little slower or faster on its way to where its subtitles are in
    /// time. One that comes to the newest there is at more than normal speed after all goes on from there at normal speed
    /// instead of stopping, as AVPlayer has it do by itself.
    func applyRate() {
        let rate = Float(isGrowing ? pace.rate : pace.speed)
        player.actionAtItemEnd = rate > 1 && isGrowing ? .none : .pause
        player.defaultRate = rate
        if player.timeControlStatus == .playing { player.rate = rate }
    }

    func load(_ resolution: PlaybackResolution) {
        load(resolution, playing: true)
    }

    /// Loads a stream, and starts it only when `playing`: a latency switch made while the viewer has the stream paused
    /// or the page stopped keeps it that way. A viewer who is back in the stream stays there, except on a TV, which plays
    /// the stream as it is now.
    func load(_ resolution: PlaybackResolution, playing: Bool) {
        if isBehind {
            guard routesToTV else { return renew(with: resolution) }
            rewind.leave()
            rewind.changes.send()
        }
        rewind.isRenewing = false
        loadGeneration += 1
        playbackIntended = playing
        self.resolution = resolution
        availableQualities = resolution.qualities
        if let saved = preferredQualityName, let match = availableQualities.first(where: { $0.name == saved }) {
            currentQuality = match
        } else {
            currentQuality = nil
        }
        if audioOnlyRequested {
            isAudioOnly = currentQuality?.isAudioOnly == true
        }
        configureAudioSession()
        stateSubject.send(.loading)
        pendingResume = nil
        directMaster = nil
        playsDirect = false

        if pinsVariant, currentQuality == nil {
            loadPinnedVariant(of: resolution, generation: loadGeneration)
            return
        }
        if let upstream = directMasterURL(for: resolution) {
            playsDirect = true
            loadDirectMaster(upstream, of: resolution, generation: loadGeneration)
            return
        }
        start(currentQuality?.url ?? resolution.masterPlaylistURL)
    }

    /// Plays `url`, or only gets it ready for someone who paused while it was on its way.
    private func start(_ url: URL, seed: String? = nil) {
        change(to: makeItem(url, seed: seed), playing: playbackIntended)
        MidgarLog.info("HLS load qualities=\(availableQualities.count) playlists=\(playlistLoader == nil ? "as linked" : "on device")", category: .playback)
    }

    /// Puts `item` on in place of what plays.
    func change(to item: AVPlayerItem, playing: Bool = true) {
        applyMutePreference()
        pace.begin()
        applyRate()
        attach(item)
        playerView.holdPicture()
        player.replaceCurrentItem(with: item)
        floating?.follow(item)
        playbackIntended = playing
        if playing { player.play() } else { player.pause() }
        startLatencySampling()
    }

    /// Twitch's own master for a standard live stream that reads its playlists on the device, or nil when the worker's
    /// proxy should serve it.
    private func directMasterURL(for resolution: PlaybackResolution) -> URL? {
        guard readsTwitchDirectly, !pinsVariant, !routesToTV, directFailures < Self.directFailureLimit else { return nil }
        return resolution.upstreamMasterURL
    }

    /// Reads Twitch's own master for the session and plays it through `TwitchPlaylistLoader`, which rewrites every
    /// variant's reloads on the device, and lists its variants as the qualities. The worker's master plays when Twitch's
    /// cannot be read.
    private func loadDirectMaster(_ upstream: URL, of resolution: PlaybackResolution, generation: Int) {
        Task { [weak self] in
            let text = await HLSPlaylistClient().playlist(at: upstream)
            guard let self, self.loadGeneration == generation else { return }
            let parsed = text.map(HLSPlaylistParser.qualities) ?? []
            guard let text, !parsed.isEmpty else {
                self.playsDirect = false
                MidgarLog.notice("HLS Twitch master unreadable on the device, playing through the worker", category: .playback)
                self.start(resolution.masterPlaylistURL)
                return
            }
            self.availableQualities = parsed
            self.directMaster = (upstream, text)
            self.start(upstream, seed: text)
            self.reapplyPreferredQuality()
            self.applyAudioOnlyVariantIfAvailable()
        }
    }

    /// Moves a standard live stream between Twitch's playlists read on the device and the worker's proxy when the audio
    /// starts or stops going to a TV, since a custom-scheme playlist cannot be handed to one.
    func followRoute() {
        guard !pinsVariant, readsTwitchDirectly, player.currentItem != nil, let resolution,
              (directMasterURL(for: resolution) != nil) != playsDirect else { return }
        MidgarLog.info("HLS route \(routesToTV ? "to a TV, playlists through the worker" : "back, playlists on device")", category: .playback)
        rewind.leave()
        rewind.changes.send()
        load(resolution, playing: playbackIntended)
    }

    /// Reads Twitch's own master for the session and plays the variant Hyper Low Latency picks, on its own and through
    /// `TwitchPlaylistLoader`, so the worker serves none of its playlists. The standard master plays when Twitch's cannot
    /// be read or offers no video.
    private func loadPinnedVariant(of resolution: PlaybackResolution, generation: Int) {
        Task { [weak self] in
            var text: String?
            if let upstream = resolution.upstreamMasterURL {
                text = await HLSPlaylistClient().playlist(at: upstream)
            }
            guard let self, self.loadGeneration == generation else { return }
            let parsed = text.map(HLSPlaylistParser.qualities) ?? []
            if !parsed.isEmpty { self.availableQualities = parsed }
            let pinned = LiveLatency.hyperQuality(from: parsed, preferredName: self.preferredQualityName)
            if let pinned, pinned.name == self.preferredQualityName { self.currentQuality = pinned }
            self.pinnedQuality = pinned
            MidgarLog.info("HLS hyper pins \(pinned?.name ?? "the standard master")", category: .playback)
            self.start(pinned?.url ?? resolution.standardPlaylistURL)
            self.applyAudioOnlyVariantIfAvailable()
        }
    }

    /// A player item for `url`: a Twitch playlist in Hyper or in a direct standard stream plays through a new
    /// `TwitchPlaylistLoader`, kept for as long as its item plays, answering its first request with `seed` when given;
    /// anything else as AVPlayer loads it.
    func makeItem(_ url: URL, seed: String? = nil) -> AVPlayerItem {
        guard pinsVariant || playsDirect, Self.isTwitchPlaylist(url) else {
            playlistLoader = nil
            return AVPlayerItem(url: url)
        }
        let (item, loader) = TwitchPlaylistLoader.item(playing: url, reading: .live(pinsVariant ? .hyper : .standard), deck: rewind.deck, captions: captions, seed: seed)
        playlistLoader = loader
        return item
    }

    private static func isTwitchPlaylist(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "ttvnw.net" || host.hasSuffix(".ttvnw.net")
    }

    func play() {
        configureAudioSession()
        playbackIntended = true
        player.play()
    }

    func pause() {
        playbackIntended = false
        player.pause()
    }

    func setQuality(_ quality: StreamQuality) {
        preferredQualityName = isAutoQuality(quality) ? nil : quality.name
        currentQuality = isAutoQuality(quality) ? nil : quality

        if isBehind, !pinsVariant { return followPicked(currentQuality ?? LiveLatency.hyperQuality(from: availableQualities)) }
        if pinsVariant {
            pin(isAutoQuality(quality) ? nil : quality)
            return
        }

        if isAutoQuality(quality) {
            currentItem?.preferredPeakBitRate = 0
            MidgarLog.info("HLS quality -> Auto", category: .playback)
            return
        }

        if let bandwidth = quality.bandwidth, qualityBelongsToMaster(quality), !quality.isAudioOnly {
            currentItem?.preferredPeakBitRate = Double(bandwidth)
            MidgarLog.info("HLS quality -> \(quality.name) peakBitRate=\(bandwidth)", category: .playback)
            return
        }

        swapVariant(to: quality)
    }

    func setMuted(_ muted: Bool) {
        let changed = muted != isMuted
        isMuted = muted
        applyMutePreference()
        if changed { configureAudioSession() }
    }

    func teardown() {
        loadGeneration += 1
        latencyTimer?.invalidate()
        latencyTimer = nil
        pendingResume = nil
        rewind.leave()
        playbackIntended = false
        detachObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        pictureInPictureController = nil
        floating?.end()
        adBreakSubject.send(nil)
        progressSubject.send(.empty)
        stateSubject.send(.idle)
        deactivateAudioSession()
        MidgarLog.info("HLS teardown", category: .playback)
    }

    /// Detaches or reattaches the AVPlayer from the on-screen AVPlayerLayer.
    /// Detaching while backgrounded is Apple's sanctioned way to keep audio running
    /// when the app leaves the foreground; PiP requires the layer attached, so
    /// callers must not detach while PiP is active.
    func setLayerAttached(_ attached: Bool) {
        let target: AVPlayer? = attached ? player : nil
        guard playerView.player !== target else { return }
        playerView.player = target
        MidgarLog.info("HLS layer \(attached ? "attached" : "detached")", category: .playback)
    }

    var audioOnlyQuality: StreamQuality? {
        availableQualities.first { $0.isAudioOnly }
    }

    /// Switches to the master's audio_only variant to save bandwidth, remembering
    /// the previous selection; switching back restores that variant or the master
    /// playlist (auto) exactly as before.
    func setAudioOnly(_ on: Bool) {
        guard on != audioOnlyRequested else { return }
        audioOnlyRequested = on
        if on {
            applyAudioOnlyVariantIfAvailable()
        } else {
            let previous = qualityBeforeAudioOnly
            let wasAuto = wasAutoBeforeAudioOnly
            qualityBeforeAudioOnly = nil
            let lastApplied = appliedAudioOnlyName
            appliedAudioOnlyName = nil
            guard isAudioOnly else {
                if let lastApplied, preferredQualityName == lastApplied {
                    preferredQualityName = nil
                }
                return
            }
            isAudioOnly = false
            tapeFollowsSound(false)
            if let previousName = previous?.name, !wasAuto,
               let match = availableQualities.first(where: { $0.name == previousName }) {
                preferredQualityName = match.name
                currentQuality = match
                swapVariant(to: match)
            } else {
                preferredQualityName = nil
                currentQuality = nil
                restoreMasterPlaylist()
            }
        }
    }

    private func applyAudioOnlyVariantIfAvailable() {
        guard audioOnlyRequested, !isAudioOnly, let audio = audioOnlyQuality else { return }
        isAudioOnly = true
        if appliedAudioOnlyName == nil {
            qualityBeforeAudioOnly = currentQuality
            wasAutoBeforeAudioOnly = currentQuality == nil
        }
        appliedAudioOnlyName = audio.name
        preferredQualityName = audio.name
        currentQuality = audio
        tapeFollowsSound(true)
        swapVariant(to: audio)
        MidgarLog.info("HLS audio-only variant applied", category: .playback)
    }

    /// Hyper Low Latency swaps to the chosen variant, or Auto's pick, instead of capping the master's bitrate, which
    /// would bring adaptive switching back.
    private func pin(_ quality: StreamQuality?) {
        guard let target = quality ?? LiveLatency.hyperQuality(from: availableQualities) else { return }
        pinnedQuality = target
        swapVariant(to: target)
        MidgarLog.info("HLS hyper quality -> \(quality?.name ?? "Auto (\(target.name))")", category: .playback)
    }

    private func restoreMasterPlaylist() {
        if pinsVariant, let pinned = LiveLatency.hyperQuality(from: availableQualities) {
            pinnedQuality = pinned
            swapVariant(to: pinned)
            return
        }
        guard !isBehind else { return followPicked(nil) }
        guard let url = resolution?.masterPlaylistURL else { return }
        let progress = progressSubject.value
        pendingResume = progress.current > 0 ? (progress.isLive ? .liveEdge : .time(player.currentTime())) : nil
        change(to: directMaster.map { makeItem($0.url, seed: $0.text) } ?? makeItem(url), playing: playbackIntended)
        MidgarLog.info("HLS restore master after audio-only", category: .playback)
    }

    var canStartPictureInPicture: Bool {
        pictureInPictureController?.isPictureInPicturePossible ?? false
    }

    var isPictureInPictureActive: Bool {
        pictureInPictureController?.isPictureInPictureActive ?? false
    }

    func startPictureInPicture() {
        pictureInPictureController?.startPictureInPicture()
    }

    func stopPictureInPicture() {
        floating?.isCalledBack = isPictureInPictureActive
        pictureInPictureController?.stopPictureInPicture()
    }

    var pictureInPictureDelegate: AVPictureInPictureControllerDelegate? {
        get { storedPictureInPictureDelegate }
        set {
            storedPictureInPictureDelegate = newValue
            pictureInPictureController?.delegate = newValue
        }
    }

    /// Takes picture in picture down while the chat keyboard is up, and brings it back after. While an
    /// AVPictureInPictureController watches the player layer, iOS 26 draws a ghost copy of the keyboard at the top of
    /// the screen as the keyboard slides in, so the controller goes before the keyboard is asked for; leaving the app
    /// while typing therefore does not start picture in picture.
    func setPictureInPictureSuspended(_ suspended: Bool) {
        if suspended {
            guard pictureInPictureController?.isPictureInPictureActive != true else { return }
            isPictureInPictureSuspended = true
            pictureInPictureController = nil
        } else if isPictureInPictureSuspended {
            isPictureInPictureSuspended = false
            renewPictureInPicture()
        }
    }

    /// Whether the window shows what `floating` draws rather than the player's layer.
    var drawsWindow: Bool {
        pictureInPictureController?.contentSource?.sampleBufferDisplayLayer != nil
    }

    /// Makes picture in picture anew for what it shows now.
    func renewPictureInPicture() {
        guard !isPictureInPictureSuspended else { return }
        configurePictureInPicture()
        pictureInPictureController?.delegate = storedPictureInPictureDelegate
    }

    /// Whether a TV has the picture.
    var playsElsewhere: Bool { externalRouteSubject.value != nil }

    private func swapVariant(to quality: StreamQuality) {
        if pinsVariant { pinnedQuality = quality }
        guard !isBehind else { return followPicked(quality) }
        let progress = progressSubject.value
        if progress.current > 0, !(pinsVariant && progress.isLive) {
            pendingResume = progress.isLive ? .liveEdge : .time(player.currentTime())
        } else {
            pendingResume = nil
        }
        change(to: makeItem(quality.url), playing: playbackIntended)
        MidgarLog.info("HLS quality swap variant -> \(quality.name)", category: .playback)
    }

    private func attach(_ item: AVPlayerItem) {
        detachObservers()
        currentItem = item
        clock = PictureClock()
        itemConfigurator?(item)
        liveLatencyConfigured = false
        item.preferredPeakBitRate = peakBitRate(for: currentQuality)
        item.preferredMaximumResolution = maximumResolution
        item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel

        item.add(metadataCollector)
        adRanges = []
        adBreakSubject.send(nil)
        installAdTimeObserver()

        observers.append(item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.handleStatus() }
        })
        observers.append(item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] item, _ in
            let isEmpty = item.isPlaybackBufferEmpty
            Task { @MainActor in
                if isEmpty { self?.stateSubject.send(.buffering) }
            }
        })
        observers.append(item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] item, _ in
            let likelyToKeepUp = item.isPlaybackLikelyToKeepUp
            Task { @MainActor in
                if likelyToKeepUp { self?.reflectTimeControlStatus() }
            }
        })
        observers.append(player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.reflectTimeControlStatus() }
        })

        let itemID = ObjectIdentifier(item)
        notificationObservers.append(NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.itemDidPlayToEnd(itemID: itemID) }
        })
        notificationObservers.append(NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let message = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?
                .localizedDescription ?? "Playback stalled"
            MainActor.assumeIsolated { self?.itemFailedToPlayToEnd(itemID: itemID, message: message) }
        })
    }

    private func handleStatus() {
        guard let item = currentItem else { return }
        switch item.status {
        case .readyToPlay:
            MidgarSignals.noteValue()
            if playsDirect { directFailures = 0 }
            if availableQualities.isEmpty {
                parseMasterIfNeeded(item)
            }
            configureLiveLatencyIfNeeded(item)
            applyPendingResume()
            easeOff()
            followRewind()
            reflectTimeControlStatus()
        case .failed:
            let message = item.error?.localizedDescription ?? "Playback failed"
            noteDirectFailure()
            stateSubject.send(.error(message))
            MidgarLog.error("HLS item failed: \(message)", category: .playback)
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    func reflectTimeControlStatus() {
        switch player.timeControlStatus {
        case .paused:
            if stateSubject.value != .ended { stateSubject.send(.paused) }
        case .waitingToPlayAtSpecifiedRate:
            stateSubject.send(.buffering)
        case .playing:
            stateSubject.send(.playing)
        @unknown default:
            break
        }
        floatingPlayback()
    }

    /// AVPlayer says what plays is at its end.
    var hasEnded: Bool { stateSubject.value == .ended }

    private func itemDidPlayToEnd(itemID: ObjectIdentifier) {
        guard let currentItem, ObjectIdentifier(currentItem) == itemID else { return }
        stateSubject.send(.ended)
    }

    private func itemFailedToPlayToEnd(itemID: ObjectIdentifier, message: String) {
        guard let currentItem, ObjectIdentifier(currentItem) == itemID else { return }
        noteDirectFailure()
        stateSubject.send(.error(message))
        MidgarLog.error("HLS failed to play to end: \(message)", category: .playback)
    }

    /// Counts a direct standard stream that failed before it was ready again; at `directFailureLimit` the page's later
    /// loads read the worker's proxy.
    private func noteDirectFailure() {
        guard playsDirect, !isBehind else { return }
        directFailures += 1
        if directFailures == Self.directFailureLimit {
            MidgarLog.notice("HLS playlists on device failed \(directFailures) times in a row, the worker serves this page", category: .playback)
        }
    }

    private func parseMasterIfNeeded(_ item: AVPlayerItem) {
        guard let url = resolution?.masterPlaylistURL else { return }
        let generation = loadGeneration
        Task { [weak self] in
            guard let text = await HLSPlaylistClient().playlist(at: url) else { return }
            let parsed = HLSPlaylistParser.qualities(text)
            guard !parsed.isEmpty, let self, self.loadGeneration == generation else { return }
            self.availableQualities = parsed
            MidgarLog.info("HLS parsed master qualities=\(parsed.count)", category: .playback)
            self.reapplyPreferredQuality()
            self.applyAudioOnlyVariantIfAvailable()
        }
    }

    /// Caps the master at the quality the viewer picked again after a reload, since a resolution never lists qualities
    /// and the pick would otherwise fall back to Auto on every token refresh or latency switch.
    private func reapplyPreferredQuality() {
        guard !pinsVariant, currentQuality == nil, let name = preferredQualityName,
              let match = availableQualities.first(where: { $0.name == name }), !match.isAudioOnly,
              let bandwidth = match.bandwidth else { return }
        currentQuality = match
        currentItem?.preferredPeakBitRate = Double(bandwidth)
        MidgarLog.info("HLS quality restored -> \(match.name)", category: .playback)
    }

    private func startLatencySampling() {
        latencyTimer?.invalidate()
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleLatency() }
        }
        RunLoop.main.add(timer, forMode: .common)
        latencyTimer = timer
    }

    /// How far behind the broadcast the picture is: now minus the program date Twitch stamps on the playing segment.
    /// Nil off a live stream, without a date, and for the nonsense an ad segment's date gives around a discontinuity.
    private func sampleLatency() {
        followRewind()
        guard !isBehind, let item = currentItem, item.duration.isIndefinite, let date = pictureDate else {
            latencySubject.send(nil)
            keepDistance(at: nil)
            return
        }
        let latency = Date().timeIntervalSince(date)
        let plausible = Self.plausibleLatency.contains(latency)
        latencySubject.send(plausible ? latency : nil)
        keepDistance(at: plausible && adBreakSubject.value == nil ? latency : nil)
        if plausible, latency < Self.liveLatencyLimit, player.timeControlStatus == .playing { rewind.liveLatency = latency }
        latencySamples += 1
        if plausible, latencySamples % Self.latencyLogEvery == 0, player.timeControlStatus == .playing {
            MidgarLog.info("HLS latency \(String(format: "%.1f", latency))s \(pinsVariant ? "hyper" : "standard")", category: .playback)
        }
    }

    private static let plausibleLatency: ClosedRange<TimeInterval> = 0.1...900
    /// A live picture further behind than this has been left behind, so it does not say where live is.
    private static let liveLatencyLimit: TimeInterval = 25
    /// Every 15th two-second sample, so the log shows how far behind a stream plays about twice a minute.
    private static let latencyLogEvery = 15

    private func applyMutePreference() {
        player.isMuted = isMuted
    }

    /// Takes over the qualities of a new session of the same stream, with the one in use among them.
    func adopt(_ qualities: [StreamQuality]) {
        availableQualities = qualities
        currentQuality = currentQuality.flatMap { current in qualities.first { $0.name == current.name } }
    }

    private func isAutoQuality(_ quality: StreamQuality) -> Bool {
        quality.name.caseInsensitiveCompare("auto") == .orderedSame
    }

    private func peakBitRate(for quality: StreamQuality?) -> Double {
        guard let quality, qualityBelongsToMaster(quality), let bandwidth = quality.bandwidth else { return 0 }
        return Double(bandwidth)
    }

    private func qualityBelongsToMaster(_ quality: StreamQuality?) -> Bool {
        guard let quality else { return false }
        return availableQualities.contains(quality)
    }

    private func applyPendingResume() {
        guard let pendingResume else { return }
        self.pendingResume = nil
        switch pendingResume {
        case .time(let time):
            jump(to: time)
        case .liveEdge:
            seekToLive()
        }
    }

    /// Keeps AVPlayer from catching up with live by itself while the viewer is back in the stream.
    func holdAwayFromLive(_ item: AVPlayerItem) {
        liveLatencyConfigured = true
        item.automaticallyPreservesTimeOffsetFromLive = false
    }

    private func configureLiveLatencyIfNeeded(_ item: AVPlayerItem) {
        guard !liveLatencyConfigured, item.duration.isIndefinite else { return }
        liveLatencyConfigured = true
        item.automaticallyPreservesTimeOffsetFromLive = true
        let recommended = item.recommendedTimeOffsetFromLive
        let target: TimeInterval
        if recommended.isValid, recommended.isNumeric, recommended.seconds > 0 {
            target = min(recommended.seconds, 6)
        } else {
            target = 6
        }
        ownOffset = target
        item.configuredTimeOffsetFromLive = CMTime(seconds: target + (keepsDistance ? pace.place() : 0), preferredTimescale: 600)
    }

    /// tvOS gets picture in picture from `AVPlayerViewController`, so the inline controller is iOS only.
    private func configurePictureInPicture() {
        #if os(iOS)
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            MidgarLog.info("HLS PiP unsupported on device", category: .playback)
            return
        }
        if let floating {
            pictureInPictureController = AVPictureInPictureController(contentSource: floating.makeSource())
            floating.controller = pictureInPictureController
        } else {
            pictureInPictureController = AVPictureInPictureController(playerLayer: playerView.playerLayer)
        }
        pictureInPictureController?.canStartPictureInPictureAutomaticallyFromInline = externalRouteSubject.value == nil
        #endif
    }

    private func configureAudioSession() {
        let options: AVAudioSession.CategoryOptions = isMuted ? [.mixWithOthers] : []
        guard options != appliedAudioOptions else { return }
        do {
            try HLSAudioSessionGate.activate {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .moviePlayback, options: options)
                try session.setActive(true)
            }
            appliedAudioOptions = options
        } catch {
            MidgarLog.notice("HLS audio session activate failed: \(error.localizedDescription)", category: .playback)
        }
    }

    /// `setActive(false)` is a synchronous round-trip to the media server that can block the main
    /// thread for hundreds of milliseconds, so it runs off the main thread: closing the mini player
    /// must not stall the run loop.
    private func deactivateAudioSession() {
        appliedAudioOptions = nil
        HLSAudioSessionGate.deactivate()
    }

    private func installAdTimeObserver() {
        if let adTimeObserver {
            player.removeTimeObserver(adTimeObserver)
            self.adTimeObserver = nil
        }
        let interval = CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        adTimeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.evaluateAdBreak()
                self?.easeOff()
                self?.followRewind()
                self?.emitProgress(time)
            }
        }
    }

    private func emitProgress(_ time: CMTime) {
        guard let item = currentItem else {
            progressSubject.send(.empty)
            return
        }
        let duration = item.duration
        let hasDuration = duration.isNumeric && duration.seconds.isFinite && duration.seconds > 0
        let current = time.seconds.isFinite ? max(0, time.seconds) : 0
        floating?.keepTime(current)
        progressSubject.send(PlaybackProgress(current: current, duration: hasDuration ? duration.seconds : 0, isLive: !hasDuration))
    }

    private func evaluateAdBreak() {
        guard let now = pictureDate else {
            adBreakSubject.send(nil)
            return
        }
        let active = adRanges.first { range in
            guard let end = range.end else { return false }
            return range.start <= now && now < end
        }
        guard let active, let end = active.end else {
            adBreakSubject.send(nil)
            return
        }
        adBreakSubject.send(max(0, end.timeIntervalSince(now)))
    }

    private func detachObservers() {
        observers.forEach { $0.invalidate() }
        observers.removeAll()
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        notificationObservers.removeAll()
        if let adTimeObserver {
            player.removeTimeObserver(adTimeObserver)
            self.adTimeObserver = nil
        }
        currentItem?.remove(metadataCollector)
    }

    isolated deinit {
        latencyTimer?.invalidate()
        if let adTimeObserver { player.removeTimeObserver(adTimeObserver) }
        observers.forEach { $0.invalidate() }
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        audioObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
}

private let twitchStitchedAdClass = "twitch-stitched-ad"

private struct AdRange: Sendable {
    let start: Date
    let end: Date?
}

extension HLSVideoPlayer: AVPlayerItemMetadataCollectorPushDelegate {
    nonisolated func metadataCollector(
        _ metadataCollector: AVPlayerItemMetadataCollector,
        didCollect metadataGroups: [AVDateRangeMetadataGroup],
        indexesOfNewGroups: IndexSet,
        indexesOfModifiedGroups: IndexSet
    ) {
        let ranges = metadataGroups
            .filter { $0.classifyingLabel == twitchStitchedAdClass }
            .map { AdRange(start: $0.startDate, end: $0.endDate) }
        let labels = Set(metadataGroups.compactMap { $0.classifyingLabel }).sorted()
        MainActor.assumeIsolated {
            if !labels.isEmpty {
                MidgarLog.info("HLS metadata labels=\(labels) adRanges=\(ranges.count)", category: .playback)
            }
            self.adRanges = ranges
            self.evaluateAdBreak()
        }
    }
}
