import AVKit
import Combine
import MediaPlayer
import UIKit
import EmbrCore
import MidgarCore

enum VideoSource: Sendable, Equatable {
    case live(login: String)
    case vod(id: String)
    case clip(url: URL)

    var isLive: Bool {
        if case .live = self { true } else { false }
    }
}

@MainActor
final class VideoViewController: UIViewController {

    var onDoubleTapToggleChat: (() -> Void)?
    var onAudioOnlyChanged: ((Bool) -> Void)?
    var onPlaybackStateChanged: ((Bool) -> Void)?
    var onProgress: ((PlaybackProgress) -> Void)?
    /// Set by a hosting channel page: on iPad the fullscreen button changes that page's layout
    /// instead of rotating the device.
    var onToggleFullscreen: (() -> Void)?
    /// The hosting page's current fullscreen state, restored when Picture in Picture ends.
    var hostImmersiveState: (() -> Bool)?
    /// Called when a TV takes the picture through AirPlay or a mirrored screen (with where it plays) and when it gives it back.
    var onExternalRouteChanged: ((ExternalRoute?) -> Void)?

    let source: VideoSource
    var player: VideoPlaying
    var resolver: PlaybackResolving
    let store: SettingsStore
    let imageLoader: ImageLoading

    let overlay = VideoOverlayView()
    let poster = UIImageView()
    var hasShownPicture = false
    let openedAt = CACurrentMediaTime()
    private var cancellables = Set<AnyCancellable>()
    private var playerCancellables = Set<AnyCancellable>()
    var pausedPart: PausedPart?
    /// Where the picture goes when the viewer takes the offer to watch what a pause made them miss.
    var missedMoment: Double?
    var onRewind: (() -> Void)?
    private var triedWebFallback = false
    private(set) var viewerGateUp = false
    private(set) var listening: ListeningController?
    private(set) var subtitles: SubtitleController?
    private var resolveTask: Task<Void, Never>?
    var lastResolution: PlaybackResolution?
    var playingLatency: LiveLatency = .standard

    var currentState: VideoState = .idle
    var isImmersive = false
    private var isResolving = false
    private var resolveGeneration = 0
    var isMuted = false
    private var clipSuppressed = false
    var lastProgress: PlaybackProgress = .empty
    var currentRate: Float = 1.0
    private(set) var adActive = false
    private var adGraceWork: DispatchWorkItem?

    var recoveryAttempts = 0
    private var recoveryWork: DispatchWorkItem?
    private var stallWork: DispatchWorkItem?
    private var stableWork: DispatchWorkItem?
    private(set) var refreshWork: DispatchWorkItem?
    /// The session ran out while the viewer had the stream paused, and is renewed when they play on.
    private var sessionIsOld = false
    var resumeTarget: TimeInterval?
    private var seekLiveOnReady = false
    var showingError = false
    var didTeardownPlayer = false
    let nowPlaying = NowPlayingCoordinator()
    var nowPlayingTitle: String?
    var nowPlayingChannelName: String?
    var nowPlayingArtwork: MPMediaItemArtwork?
    var artworkURL: URL?
    private(set) var isAudioOnly = false
    private static let maxRecoveryAttempts = 6

    var isSeekableSource: Bool {
        switch source {
        case .live: return false
        case .vod, .clip: return true
        }
    }

    private var isClipSource: Bool {
        if case .clip = source { return true }
        return false
    }

    var dragStartCenter: CGPoint = .zero
    lazy var swipeDown: UIPanGestureRecognizer = {
        let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handleSwipeDown(_:)))
        recognizer.delaysTouchesEnded = false
        return recognizer
    }()

    private(set) var streamActive: Bool
    /// Whether the player goes on once the one it stands still for is gone; nil while it stands still for none.
    var goesOnAfterHold: Bool?
    /// Whether the player is about to play by itself: its stream is being looked up, or tried again after an error.
    var isComing: Bool { isResolving || recoveryWork != nil }

    /// Set while the floating player owns this stream rather than a channel page, so the page that
    /// let it go cannot tear it down as its own view leaves the hierarchy.
    private(set) var isSessionOwned = false

    /// Set while the picture is a thumbnail in the floating bar: its own controls belong to the
    /// page, and the bar's take their place.
    private(set) var isMiniPlayer = false

    /// Whether the stream has something worth carrying out of its page: a paused live stream still
    /// does, while an offline or failed one has nothing to hand on.
    var canHandOff: Bool { (goesOnAfterHold ?? streamActive) && !showingError && !didTeardownPlayer }

    init(
        source: VideoSource,
        player: VideoPlaying = VideoViewController.makeDefaultPlayer(),
        resolver: PlaybackResolving = PlaybackResolver.shared,
        store: SettingsStore = .shared,
        imageLoader: ImageLoading = ImageLoader.shared,
        active: Bool = true
    ) {
        self.source = source
        self.player = player
        self.resolver = resolver
        self.store = store
        self.imageLoader = imageLoader
        self.streamActive = active
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func makeDefaultPlayer() -> VideoPlaying {
        #if DEBUG
        if DemoWorld.isActive { return DemoVideoPlayer() }
        #endif
        return HLSVideoPlayer()
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        OrientationCoordinator.isPhone ? [.portrait, .landscapeLeft, .landscapeRight] : .all
    }

    override var prefersStatusBarHidden: Bool { isStandaloneFullscreen }
    override var prefersHomeIndicatorAutoHidden: Bool { isStandaloneFullscreen }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Fold.relayout(view)
        installPlayerView()
        installOverlay()
        bindPlayer()
        observeLifecycle()
        observeLatencySetting()
        observeFloating()
        observeFloatingSetting()
        listening = ListeningController(page: self)
        subtitles = makeSubtitles()
        startPlayback()
        #if DEBUG
        applyScreenshotExternalRoute()
        listening?.beginCheckIfAsked()
        poseRewindIfAsked()
        poseFloatingIfAsked()
        #endif
    }

    var isPiPActive = false
    weak var floatingChat: FloatingChatSource?
    var returnsFromBackground = false
    var pendingAudioOnlyOnPiPStop = false
    var externalRoute: ExternalRoute?
    var externalRouteEndWork: DispatchWorkItem?

    /// Follows the Hyper switch in Settings and the Founding Member purchase it comes with.
    private func observeLatencySetting() {
        store.changes.map { _ in () }
            .merge(with: SupporterStore.shared.changes)
            .receive(on: DispatchQueue.main)
            .compactMap { [weak self] in self?.requestedLatency }
            .removeDuplicates()
            .sink { [weak self] latency in self?.switchLatency(to: latency) }
            .store(in: &cancellables)
    }

    private func observeFloatingSetting() {
        store.changes.map(\.floatingChat)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.settleFloating() }
            .store(in: &cancellables)
    }

    /// Resolves the stream again for a Founding Member who turned Hyper on while playing a session resolved without
    /// its Hyper link: a new Twitch session, since the old one cannot gain one.
    func resolveAgainForHyper() {
        guard !isResolving else { return }
        MidgarLog.info("live latency -> hyper needs a new session", category: .playback)
        reload(preservingPosition: false)
    }

    private func observeLifecycle() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleForeground),
            name: UIApplication.didBecomeActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil
        )
        NetworkMonitor.shared.restored
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MidgarLog.info("network restored, recovering playback", category: .playback)
                self?.handleForeground()
            }
            .store(in: &cancellables)
    }

    @objc func handleBackground() {
        guard !isPiPActive, !isPlayingExternally,
              (player as? HLSVideoPlayer)?.isPictureInPictureActive != true else { return }
        (player as? HLSVideoPlayer)?.floatingCalledOff()
        if store.current.backgroundAudio == false {
            player.pause()
        } else {
            setLayerAttached(false)
        }
    }

    @objc private func handleWillEnterForeground() {
        reattachLayerIfNeeded()
        returnsFromBackground = true
    }

    private func reattachLayerIfNeeded() {
        guard !isAudioOnly else { return }
        setLayerAttached(true)
    }

    private func setLayerAttached(_ attached: Bool) {
        (player as? HLSVideoPlayer)?.setLayerAttached(attached)
    }

    @objc private func handleForeground() {
        reattachLayerIfNeeded()
        if returnsFromBackground {
            returnsFromBackground = false
            reclaimPictureInPicture(on: "return to the app")
        }
        if !isPiPActive { (player as? HLSVideoPlayer)?.floatingCalledOff() }
        guard streamActive, !isResolving, !showingError else { return }
        switch currentState {
        case .idle, .ended:
            recoveryAttempts = 0
            reload(preservingPosition: true)
        case .buffering:
            catchUpWithLive()
            player.play()
        case .playing:
            player.play()
        case .paused, .loading, .error:
            break
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isStandalone {
            (tabBarController as? RootTabBarController)?.beginPlayback()
        }
        OrientationCoordinator.phoneMask = [.portrait, .landscapeLeft, .landscapeRight]
        UIApplication.shared.isIdleTimerDisabled = store.current.keepScreenAwake
        Haptics.prepareImpact(.medium)
    }

    /// The window only knows which orientations a video allows once this page is on screen, so it
    /// is asked again here; until then it keeps the portrait-only answer it was given while browsing.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if !isMiniPlayer { PlayerTurns.take(self) }
        reclaimPictureInPicture(on: "return to the stream")
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        OrientationCoordinator.phoneMask = [.portrait, .landscapeLeft, .landscapeRight]
        if isStandaloneFullscreen {
            isStandaloneFullscreen = false
            navigationController?.setNavigationBarHidden(false, animated: animated)
        }
        if isStandalone, isMovingFromParent {
            (tabBarController as? RootTabBarController)?.endPlayback()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        if isBeingRemovedFromHierarchy {
            teardownPlayerIfNeeded()
        }
    }

    private var isBeingRemovedFromHierarchy: Bool {
        if isSessionOwned { return false }
        var ancestor: UIViewController? = self
        while let current = ancestor {
            if current.isMovingFromParent || current.isBeingDismissed { return true }
            ancestor = current.parent
        }
        return false
    }

    /// From here on the stream outlives the view it plays in, until a page that shows it has come to rest: leaving the
    /// floating player for that page is told to the player late, sometimes as if it were going away for good.
    func beginSessionOwnership() {
        isSessionOwned = true
    }

    func endSessionOwnership() {
        isSessionOwned = false
    }

    /// Hands the picture to the floating bar's thumbnail. The overlay steps aside; everything the
    /// stream needs to keep playing stays exactly as it was.
    func setMiniPlayerMode(_ mini: Bool) {
        guard mini != isMiniPlayer else { return }
        isMiniPlayer = mini
        overlay.isHidden = mini
        swipeDown.isEnabled = !mini
        if mini {
            overlay.hideControls()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        player.view.frame = playerFrame
        (player as? HLSVideoPlayer)?.floating?.stage.frame = playerFrame
    }

    /// A video that has the page to itself sits in the top region while the device is folded like a
    /// laptop, so the picture stays off the crease and the controls on the overlay keep to the
    /// stable half below it.
    private var playerFrame: CGRect {
        guard isStandalone, !isStandaloneFullscreen, case .horizontal(let minY, _)? = Fold.region(in: view),
              minY > view.bounds.height / 4 else { return view.bounds }
        return CGRect(x: 0, y: 0, width: view.bounds.width, height: minY)
    }

    /// An inactive stream also drops a playlist lookup in flight, which would otherwise start the stream when it lands. Its
    /// session still runs out on time, and is renewed when it plays on.
    func setStreamActive(_ active: Bool) {
        guard !isHeld else { return goesOnAfterHold = active }
        guard active != streamActive else { return }
        streamActive = active
        guard active else {
            stopRecovering()
            cancelResolve()
            player.pause()
            return
        }
        recoveryAttempts = 0
        if !isAudioOnly {
            (player as? HLSVideoPlayer)?.setAudioOnly(false)
            setLayerAttached(true)
        }
        switch currentState {
        case .idle, .ended, .error:
            resolveAndLoad()
        default:
            catchUpWithLive()
            player.play()
        }
    }

    /// Everything opened over a full-screen picture keeps clear of the hidden status bar, whoever made it.
    override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        SheetShape.keepUnderHiddenBar(controller, over: self)
        super.present(controller, animated: animated, completion: completion)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.setNeedsStatusBarAppearanceUpdate()
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
        })
    }

    var isStandaloneFullscreen = false
    var isPlaying: Bool { currentState == .playing }

    private func installPlayerView() {
        let playerView = player.view
        playerView.frame = view.bounds
        playerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(playerView)
    }

    private func installOverlay() {
        overlay.delegate = self
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        if let hls = player as? HLSVideoPlayer {
            hls.pictureInPictureDelegate = self
            overlay.setPictureInPictureEnabled(AVPictureInPictureController.isPictureInPictureSupported())
            overlay.setAirPlayHidden(false)
        } else {
            overlay.setPictureInPictureEnabled(false)
            overlay.setAirPlayHidden(true)
        }

        overlay.setSeekable(isSeekableSource)
        overlay.setLive(!isSeekableSource)

        swipeDown.delegate = self
        view.addGestureRecognizer(swipeDown)
    }

    private func bindPlayer() {
        playerCancellables = Set(bindRewind())
        player.statePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.apply(state)
            }
            .store(in: &playerCancellables)

        (player as? WebViewPlayer)?.viewerGatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] up in
                self?.setViewerGate(up)
            }
            .store(in: &playerCancellables)

        player.pictureReadyPublisher
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.pictureBecameReady() }
            }
            .store(in: &playerCancellables)

        player.latencyPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] latency in
                self?.overlay.setLatency(latency)
            }
            .store(in: &playerCancellables)

        player.adBreakPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] remaining in
                self?.handleAdBreak(remaining)
            }
            .store(in: &playerCancellables)

        player.progressPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] progress in
                guard let self else { return }
                self.lastProgress = progress
                self.overlay.setProgress(progress)
                self.onProgress?(progress)
            }
            .store(in: &playerCancellables)

        (player as? HLSVideoPlayer)?.externalRoutePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] route in
                self?.externalRouteDidChange(route)
            }
            .store(in: &playerCancellables)

        (player as? HLSVideoPlayer)?.tvRoutePublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.switchLatency(to: self.requestedLatency)
                (self.player as? HLSVideoPlayer)?.followRoute()
            }
            .store(in: &playerCancellables)
    }

    /// Last-resort fallback: when the ad-stripped HLS path can't recover, swap to
    /// the compliant Twitch web embed (anonymous, shows ads, but resilient).
    func swapToWebPlayer() {
        guard !(player is WebViewPlayer), !triedWebFallback else { return }
        triedWebFallback = true
        recoveryAttempts = 0
        cancelRecoveryTimers()
        MidgarLog.info("HLS recovery exhausted — falling back to web player", category: .playback)
        installWebPlayer()
        resolveAndLoad()
    }

    /// Starts playback, first moving a live channel onto the web embed when the Worker's
    /// remote switch says the native path is out of service.
    private func startPlayback() {
        if case .live = source, RemoteConfigService.shared.startsLiveInEmbed, !(player is WebViewPlayer) {
            triedWebFallback = true
            MidgarLog.info("remote config routes live playback to the web player", category: .playback)
            installWebPlayer()
        }
        guard streamActive else { return }
        resolveAndLoad()
    }

    private func installWebPlayer() {
        if isAudioOnly { clearAudioOnlyState() }
        let previous = player
        previous.teardown()
        previous.view.removeFromSuperview()

        let web = WebViewPlayer()
        player = web
        overlay.setHyperLatency(false)
        overlay.setCaptions(available: false)
        overlay.setSeekable(false)
        let playerView = web.view
        playerView.frame = view.bounds
        playerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(playerView, belowSubview: overlay)
        bindPlayer()
        applyExternalRoute(nil)

        applyMute()
        overlay.setPictureInPictureEnabled(false)
        overlay.setAirPlayHidden(true)
        overlay.clearError()
        overlay.setReconnecting(false)
    }

    /// Sound steps aside while the clips feed plays over this stream, on top of the viewer's own
    /// choice, and comes back to exactly that choice when the feed closes.
    func setSuppressedMute(_ suppressed: Bool) {
        guard suppressed != clipSuppressed else { return }
        clipSuppressed = suppressed
        if !adActive { applyMute() }
        MidgarLog.info(
            suppressed ? "clip playback silenced the live stream" : "live stream sound restored after clips",
            category: .playback
        )
    }

    /// The one place sound is decided: the viewer's mute, plus whatever has the stream stepped aside.
    func applyMute() {
        let effective = isMuted || clipSuppressed
        player.setMuted(effective)
        overlay.setMuted(effective)
    }

    private func handleAdBreak(_ remaining: TimeInterval?) {
        #if DEBUG
        if ScreenshotHarness.isPosing { return }
        #endif
        if let remaining {
            adGraceWork?.cancel()
            adGraceWork = nil
            overlay.updateAdCountdown(remaining)
            if !adActive {
                adActive = true
                player.setMuted(true)
                overlay.setMuted(true)
                MidgarLog.info("ad break started", category: .playback)
            }
        } else if adActive, adGraceWork == nil {
            let work = DispatchWorkItem { [weak self] in self?.endAdSession() }
            adGraceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
        }
    }

    private func endAdSession() {
        guard liftAdCover() else { return }
        MidgarLog.info("ad break ended", category: .playback)
        catchUpWithLive()
    }

    @discardableResult
    private func liftAdCover() -> Bool {
        adGraceWork?.cancel()
        adGraceWork = nil
        guard adActive else { return false }
        adActive = false
        overlay.updateAdCountdown(nil)
        applyMute()
        return true
    }

    private func apply(_ state: VideoState) {
        guard !didTeardownPlayer else { return }
        currentState = state
        if state != .playing { stableWork?.cancel(); stableWork = nil }
        notePause(state)
        switch state {
        case .loading, .buffering:
            overlay.setBuffering(true)
            startStallWatchdog()
        case .playing:
            registerRemoteCommands()
            showingError = false
            overlay.clearError()
            overlay.setReconnecting(false)
            overlay.setBuffering(false)
            overlay.setPlaying(true)
            recoveryWork?.cancel(); recoveryWork = nil
            stallWork?.cancel(); stallWork = nil
            armStabilityReset()
            applyPendingSeek()
        case .paused:
            overlay.setReconnecting(false)
            overlay.setBuffering(false)
            overlay.setPlaying(false)
            stallWork?.cancel(); stallWork = nil
        case .idle:
            overlay.setReconnecting(false)
            overlay.setBuffering(false)
            if overlay.hasReportedPlayback { overlay.setPlaying(false) }
            stallWork?.cancel(); stallWork = nil
        case .ended:
            overlay.setReconnecting(false)
            overlay.setBuffering(false)
            overlay.setPlaying(false)
            stallWork?.cancel(); stallWork = nil
            handleStreamEnded()
        case .error(let message):
            overlay.setReconnecting(false)
            overlay.setBuffering(false)
            overlay.setPlaying(false)
            handlePlaybackError(message)
        }
        updateNowPlaying()
        onPlaybackStateChanged?(state == .playing)
        if sessionIsOld, state == .playing || state == .buffering { renewSession() }
    }

    /// A live source reaching `.ended` means the broadcast stopped (went offline),
    /// not a playback fault — present a calm offline notice, never the error card.
    /// AVPlayer also says so when it loses its place in a stream Twitch is still writing, as in an ad right after a
    /// reload (2026-12-23), which is a fault to recover from.
    /// A seekable VOD/clip reaching `.ended` is a normal finish; leave controls be.
    private func handleStreamEnded() {
        guard !showingError else { return }
        switch source {
        case .live where rewinding?.isStreamGoingOn == true:
            handlePlaybackError("the player came to an end, the stream did not")
        case .live(let login):
            liftAdCover()
            cancelRecoveryTimers()
            recoveryAttempts = 0
            showingError = true
            dropPoster(animated: true)
            rewinding?.forgetStream()
            MidgarLog.info("live source ended — presenting offline notice", category: .playback)
            overlay.showEnded(String(localized: "\(login) is offline."), symbol: "tv.slash")
        case .vod, .clip:
            break
        }
    }

    func setAudioOnly(_ on: Bool) {
        guard on != isAudioOnly, case .live = source else { return }
        isAudioOnly = on
        if on {
            dropPoster(animated: false)
            if isPiPActive {
                pendingAudioOnlyOnPiPStop = true
                (player as? HLSVideoPlayer)?.stopPictureInPicture()
            } else {
                enterAudioOnlyPlayback()
            }
        } else {
            pendingAudioOnlyOnPiPStop = false
            setLayerAttached(true)
            (player as? HLSVideoPlayer)?.setAudioOnly(false)
        }
        if !isPiPActive { settleFloating() }
        MidgarLog.info("audio-only \(on ? "enabled" : "disabled")", category: .playback)
        onAudioOnlyChanged?(on)
    }

    func enterAudioOnlyPlayback() {
        (player as? HLSVideoPlayer)?.setAudioOnly(true)
        setLayerAttached(false)
    }

    func exitAudioOnlyKeepingPlayerVariant() {
        guard isAudioOnly else { return }
        clearAudioOnlyState()
    }

    private func clearAudioOnlyState() {
        isAudioOnly = false
        pendingAudioOnlyOnPiPStop = false
        onAudioOnlyChanged?(false)
    }

    func teardownPlayerIfNeeded() {
        guard !didTeardownPlayer else { return }
        didTeardownPlayer = true
        endHyperTaste()
        subtitles?.stop()
        listening?.stop()
        cancelRecoveryTimers()
        cancelResolve()
        overlay.setReconnecting(false)
        overlay.setBuffering(false)
        nowPlaying.clear()
        player.teardown()
        PlayerTurns.leave(self)
    }

    /// Reset the recovery budget only after sustained playback, so a stream that
    /// flaps .playing→.error every second walks up to the cap instead of resetting
    /// the counter each blip and reloading forever.
    private func armStabilityReset() {
        stableWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.recoveryAttempts = 0 }
        stableWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func applyPendingSeek() {
        if let target = resumeTarget {
            resumeTarget = nil
            if isSeekableSource { player.seek(to: target) }
        }
        if seekLiveOnReady {
            seekLiveOnReady = false
            catchUpWithLive()
        }
    }

    private func handlePlaybackError(_ message: String) {
        guard !isResolving, !showingError else { return }
        if adActive {
            MidgarLog.info("ad-break reload: \(message)", category: .playback)
            reload(preservingPosition: false)
            return
        }
        MidgarLog.notice("playback error, scheduling recovery: \(message)", category: .playback)
        scheduleRecovery()
    }

    /// Bounded exponential-backoff recovery: re-resolve and reload, escalating the
    /// delay each attempt, and only surfacing the manual error card after the cap —
    /// so a transient blip self-heals instead of parking the user on an error.
    /// Twitch's viewer gate is the web page's to answer: while it is up the overlay steps aside so the tap reaches its
    /// Start Watching button, the page's own bar stays up as the way out, and a stream that is not playing yet is not
    /// treated as stalled.
    private func setViewerGate(_ up: Bool) {
        guard up != viewerGateUp else { return }
        viewerGateUp = up
        MidgarLog.info("web player viewer gate \(up ? "shown" : "accepted")", category: .playback)
        if up {
            recoveryWork?.cancel(); recoveryWork = nil
            stallWork?.cancel(); stallWork = nil
            overlay.setReconnecting(false)
            overlay.setBuffering(false)
        } else {
            recoveryAttempts = 0
        }
        overlay.holdControls(up)
        overlay.isUserInteractionEnabled = !up
        UIView.animate(withDuration: 0.2) { self.overlay.alpha = up ? 0 : 1 }
    }

    private func scheduleRecovery() {
        guard streamActive, !isResolving, !adActive, !viewerGateUp else { return }
        recoveryWork?.cancel(); recoveryWork = nil
        guard recoveryAttempts < Self.maxRecoveryAttempts else {
            if UIApplication.shared.applicationState != .active {
                let work = DispatchWorkItem { [weak self] in self?.reload(preservingPosition: true, isRecovery: true) }
                recoveryWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 16, execute: work)
                return
            }
            if !triedWebFallback, !(player is WebViewPlayer) {
                swapToWebPlayer()
                return
            }
            showingError = true
            stallWork?.cancel(); stallWork = nil
            overlay.setReconnecting(false)
            player.pause()
            MidgarLog.failure(.playback, .unknown, "playback stopped after \(recoveryAttempts) recoveries", category: .playback)
            overlay.showError(String(localized: "Playback stopped. Check your connection and try again."), symbol: "exclamationmark.triangle", canRetry: true)
            return
        }
        let delay = min(pow(2.0, Double(recoveryAttempts)), 16)
        recoveryAttempts += 1
        overlay.setBuffering(true)
        overlay.setReconnecting(true)
        let work = DispatchWorkItem { [weak self] in self?.reload(preservingPosition: true, isRecovery: true) }
        recoveryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func reload(preservingPosition: Bool, isRecovery: Bool = false) {
        isRecovery ? recoveryWork = nil : overlay.setReconnecting(false)
        if preservingPosition, isSeekableSource, lastProgress.current > 0 {
            resumeTarget = lastProgress.current
        }
        seekLiveOnReady = source.isLive && !isBehind
        resolveAndLoad()
    }

    private func startStallWatchdog() {
        guard !adActive, !showingError, !viewerGateUp else { return }
        stallWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.handleStall() }
        stallWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private func handleStall() {
        stallWork = nil
        guard streamActive, !isResolving, !adActive else { return }
        switch currentState {
        case .buffering, .loading:
            MidgarLog.notice("stall watchdog fired after 15s buffering", category: .playback)
            scheduleRecovery()
        default:
            break
        }
    }

    /// Takes a new session before the old one runs out. A stream the viewer paused waits with it until they play on: it
    /// would start by itself or lose its place.
    func renewSession() {
        sessionIsOld = currentState == .paused
        guard !sessionIsOld else { return }
        reload(preservingPosition: true)
    }

    private func scheduleTokenRefresh(_ expiresAt: Date?) {
        refreshWork?.cancel()
        refreshWork = nil
        sessionIsOld = false
        guard !isClipSource else { return }
        let interval: TimeInterval = expiresAt.map { max(60, $0.timeIntervalSinceNow - 120) } ?? (50 * 60)
        let work = DispatchWorkItem { [weak self] in
            MidgarLog.info("playback token nearing expiry, re-resolving", category: .playback)
            self?.renewSession()
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
    }

    private func stopRecovering() {
        recoveryWork?.cancel(); recoveryWork = nil
        stallWork?.cancel(); stallWork = nil
        stableWork?.cancel(); stableWork = nil
    }

    private func cancelRecoveryTimers() {
        stopRecovering()
        refreshWork?.cancel(); refreshWork = nil
        resumeTarget = nil
        seekLiveOnReady = false
    }

    private func cancelResolve() {
        resolveTask?.cancel()
        resolveTask = nil
        resolveGeneration += 1
        isResolving = false
    }

    func resolveAndLoad() {
        guard streamActive else { return }
        resolveTask?.cancel()
        overlay.clearError()
        overlay.setBuffering(true)
        if case .live(let login) = source, let web = player as? WebViewPlayer {
            isResolving = false
            web.loadChannel(login)
            return
        }
        isResolving = true
        resolveGeneration += 1
        let generation = resolveGeneration, isWaitedFor = player.playbackIntended
        let wantsHyperLink = wantsHyperLink
        resolveTask = Task { [weak self] in
            guard let self else { return }
            do {
                let pass = wantsHyperLink ? await self.hyperPass() : nil
                let resolved = try await self.resolve(hyper: pass)
                if Task.isCancelled || generation != self.resolveGeneration { return }
                self.isResolving = false
                guard !isWaitedFor || self.player.playbackIntended else { return self.keepPaused() }
                let current = self.effectiveLatency(for: resolved)
                let resolution = self.inLatency(resolved, current)
                self.lastResolution = resolution
                self.playingLatency = current
                let hyper = current == .hyper && !(self.player is WebViewPlayer)
                if let hls = self.player as? HLSVideoPlayer {
                    hls.pinsVariant = hyper
                    hls.readsTwitchDirectly = self.source.isLive
                }
                self.overlay.setHyperLatency(hyper)
                self.settleHyperTaste(playing: current, offered: resolved.offersHyper)
                self.player.load(resolution)
                self.listening?.streamLoaded(resolution, isLive: self.source.isLive)
                self.scheduleTokenRefresh(resolution.expiresAt)
            } catch {
                if Task.isCancelled || generation != self.resolveGeneration { return }
                self.isResolving = false
                self.handleResolveFailure(error)
            }
        }
    }

    /// The viewer paused while a new session was on its way, so it is taken when they play on.
    private func keepPaused() {
        sessionIsOld = true
        overlay.setBuffering(false)
    }

    private func handleResolveFailure(_ error: Error) {
        let apiError = error as? APIError
        if apiError == .notFound || apiError == .forbidden {
            recoveryAttempts = 0
            recoveryWork?.cancel(); recoveryWork = nil
            overlay.setReconnecting(false)
            if rewinding?.outliveStream() == true {
                MidgarLog.info("resolve: channel offline, what was watched plays on", category: .playback)
                return overlay.setBuffering(currentState == .buffering)
            }
            showingError = true
            rewinding?.forgetStream()
            MidgarLog.info("resolve: channel offline (\(error.localizedDescription))", category: .playback)
            overlay.setPlaying(false)
            overlay.showEnded(offlineMessage, symbol: "tv.slash")
        } else {
            MidgarLog.notice("resolve failed (\(error.localizedDescription)), scheduling recovery", category: .playback)
            overlay.setPlaying(false)
            scheduleRecovery()
        }
    }

    private var offlineMessage: String {
        if case .live(let login) = source { return String(localized: "\(login) isn't live right now.") }
        return String(localized: "This content isn't available right now.")
    }

    private func resolve(hyper: HyperPass?) async throws -> PlaybackResolution {
        switch source {
        case .live(let login):
            return try await resolver.resolveLive(channelLogin: login, hyper: hyper)
        case .vod(let id):
            return try await resolver.resolveVOD(videoID: id)
        case .clip(let url):
            return PlaybackResolution(masterPlaylistURL: url, qualities: [], expiresAt: nil)
        }
    }

    func dismissSelf() {
        if isStandalone {
            teardownPlayerIfNeeded()
        }
        if let navigationController, navigationController.viewControllers.first !== self {
            navigationController.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    isolated deinit {
        resolveTask?.cancel()
        adGraceWork?.cancel()
        externalRouteEndWork?.cancel()
        teardownPlayerIfNeeded()
        NotificationCenter.default.removeObserver(self)
    }
}
