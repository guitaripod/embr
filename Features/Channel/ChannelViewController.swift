import UIKit
import AuthenticationServices
import Combine
import EmbrCore
import MidgarCore

@MainActor
final class ChannelViewController: UIViewController {
    private let channel: ChannelInfo
    private let auth: AuthService
    private let store: SettingsStore

    private(set) var chatController: ChatViewController?
    private(set) var videoController: VideoViewController?
    private var chatLoggedIn: Bool?
    private var mode = ChannelPlaybackMode()
    private let miniPlayer = MiniPlayerBarView()
    private var cancellables = Set<AnyCancellable>()

    private lazy var screenBar = ScreenBar(controller: self)
    private lazy var chatOnlyItem = UIBarButtonItem(
        title: String(localized: "Chat only"),
        image: UIImage(systemName: "bubble.left.and.bubble.right"),
        target: self,
        action: #selector(toggleChatOnly)
    )

    private lazy var videosItem = UIBarButtonItem(
        title: String(localized: "Videos"),
        image: UIImage(systemName: "film.stack"),
        target: self,
        action: #selector(showVideos)
    )

    private lazy var favoriteItem = UIBarButtonItem(
        title: String(localized: "Favorite"),
        image: UIImage(systemName: "star"),
        target: self,
        action: #selector(toggleFavorite)
    )

    @objc private func toggleFavorite() {
        let added = FavoritesStore.shared.toggle(
            id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName)
        Haptics.notify(added ? .success : .warning)
    }

    private func updateFavoriteButton() {
        let isFavorite = FavoritesStore.shared.isFavorite(channel.id)
        favoriteItem.image = UIImage(systemName: isFavorite ? "star.fill" : "star")
        favoriteItem.title = isFavorite
            ? String(localized: "Favorited")
            : String(localized: "Favorite")
        favoriteItem.accessibilityLabel = isFavorite
            ? String(localized: "Remove from Favorites")
            : String(localized: "Add to Favorites")
        playerChrome.setFavorite(isFavorite)
    }

    /// The foot of a vertical bar carries this page's own rooms and its one-press actions; without
    /// a vertical bar the same items sit in the navigation bar, and a page whose video holds the top
    /// of the screen carries them in the chrome floated over the picture.
    private func applyScreenBar() {
        screenBar.set([chatOnlyItem, videosItem, favoriteItem])
        screenBar.setKeyboardDismiss(true)
        playerChrome.setShowsActions(!VerticalBar.isPresent(in: traitCollection))
    }

    private func observeFavorites() {
        FavoritesStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateFavoriteButton() }
            }
            .store(in: &cancellables)
    }

    /// The chrome over the picture stands in for the bar this page hides while the video has the top
    /// of the screen: the way back, the channel's name and the page's own rooms.
    private func setUpPlayerChrome() {
        playerChrome.titleText = channel.broadcasterName
        playerChrome.onBack = { [weak self] in self?.goBack() }
        playerChrome.onFavorite = { [weak self] in self?.toggleFavorite() }
        playerChrome.onVideos = { [weak self] in self?.showVideos() }
        playerChrome.onChatOnly = { [weak self] in self?.toggleChatOnly() }
    }

    private func goBack() {
        guard let navigationController else { return }
        guard navigationController.viewControllers.first !== self else {
            navigationController.dismiss(animated: true)
            return
        }
        navigationController.popViewController(animated: true)
    }

    /// A hidden bar takes UIKit's swipe back with it, so the page lends the navigation controller a
    /// delegate that allows the gesture on any page with somewhere to go back to, and gives the
    /// system's own delegate back when the bar returns.
    private func applySwipeBack(enabled: Bool) {
        guard let gesture = navigationController?.interactivePopGestureRecognizer else { return }
        if enabled {
            guard gesture.delegate !== self else { return }
            systemPopDelegate = gesture.delegate
            gesture.delegate = self
            gesture.isEnabled = true
        } else if gesture.delegate === self, let systemPopDelegate {
            gesture.delegate = systemPopDelegate
            self.systemPopDelegate = nil
        }
    }

    @objc private func showVideos() {
        navigationController?.pushViewController(
            ChannelVideosViewController(broadcasterID: channel.id, channelName: channel.broadcasterName),
            animated: true
        )
    }

    private let containerStack = UIStackView()
    private let mainColumn = UIStackView()
    private let mainSpacer = UIView()
    private let foldGap = UIView()
    private var foldGapHeight: NSLayoutConstraint!
    private var videoHeightConstraint: NSLayoutConstraint?
    private let videoContainer = UIView()
    private let chatContainer = UIView()
    private let dividerHandle = ColumnDividerView()
    private let infoView = StreamInfoView()
    private let aboutView = ChannelAboutView()
    private let playerChrome = PlayerChromeView()
    private var systemPopDelegate: UIGestureRecognizerDelegate?
    private var gameToOpen: GameCategory?

    /// How the page is arranged: video above chat, video beside a chat column (iPad, wide
    /// windows), or video filling the screen with chat floating over it.
    private enum Arrangement: Equatable {
        case stacked
        case sideBySide
        case immersive
    }

    private struct LayoutState: Equatable {
        var arrangement: Arrangement
        var showsInfo: Bool
        var hidesNavigationBar: Bool
        var hidesSystemChrome: Bool
        var showsOverlayBackButton: Bool
        var centersChatColumn: Bool
        var fold: FoldRegion?
        var showsPlayerChrome: Bool
    }

    private static let sideBySideMinimumWidth: CGFloat = 600
    private static let minimumFoldColumn: CGFloat = 240
    private static let minimumChatForEventCard: CGFloat = 320
    private static let chatColumnWidthKey = "channel.chatColumnWidth"
    private static let chatColumnMaximumWidth: CGFloat = 720

    private var appliedLayout: LayoutState?
    private var isApplyingLayout = false
    private var prefersFullscreen = false
    private var edgeConstraints: [NSLayoutConstraint] = []
    private var safeAreaEdgeConstraints: [NSLayoutConstraint] = []
    private var centeredColumnConstraints: [NSLayoutConstraint] = []
    private var chatWidthConstraint: NSLayoutConstraint?
    private var chatColumnWidth: CGFloat = {
        let stored = UserDefaults.standard.double(forKey: chatColumnWidthKey)
        return stored > 0 ? CGFloat(stored) : 0
    }()
    private var dividerStartWidth: CGFloat = 0
    private lazy var dividerPan = UIPanGestureRecognizer(target: self, action: #selector(handleDividerPan(_:)))
    private var isVideoFullscreen = false
    private let chatOverlay = UIView()
    private lazy var chatOverlayDoubleTap: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleOverlayDoubleTap))
        recognizer.numberOfTapsRequired = 2
        recognizer.cancelsTouchesInView = false
        return recognizer
    }()

    private let eventCard = ChannelEventCardView()
    private let eventBackdrop = UIView()
    private var eventCardHasContent = false
    private var isChatComposing = false
    private lazy var eventsPoller = ChannelEventsPoller(login: channel.broadcasterLogin)
    private lazy var liveStatsPoller = LiveStatsPoller(userID: channel.id)
    private var dismissedEventID: String?
    private var currentEventID: String?

    init(channel: ChannelInfo, auth: AuthService = AuthService.shared, store: SettingsStore = .shared) {
        self.channel = channel
        self.auth = auth
        self.store = store
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var broadcasterID: String { channel.id }

    var player: VideoViewController? { videoController }

    /// Single-key shortcuts stand down while the viewer types a chat message.
    var isTypingInChat: Bool { chatController?.isComposing ?? false }

    func toggleFavoriteFromCommand() {
        toggleFavorite()
    }

    private var reviewWatchWork: DispatchWorkItem?
    private var hasCountedWatch = false

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        OrientationCoordinator.isPhone ? [.portrait, .landscapeLeft, .landscapeRight] : .all
    }

    override var prefersStatusBarHidden: Bool { currentLayout.hidesSystemChrome }
    override var prefersHomeIndicatorAutoHidden: Bool { currentLayout.hidesSystemChrome }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    private var currentLayout: LayoutState {
        appliedLayout ?? layoutState(for: view.bounds.size)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        scheduleReviewWatchSuccess()
        navigationController?.setNavigationBarHidden(currentLayout.hidesNavigationBar, animated: animated)
        applySwipeBack(enabled: currentLayout.hidesNavigationBar)
        applyScreenBar()
        (tabBarController as? RootTabBarController)?.beginPlayback(keepsRails: currentLayout.arrangement == .sideBySide)
        eventsPoller.start()
        liveStatsPoller.start()
        eventCard.resume()
    }

    /// Stage Manager and the app switcher label the window with the channel being watched.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("channel", feature: true)
        view.window?.windowScene?.title = channel.broadcasterName
        NowPlaying.shared.show(channel)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard navigationController?.viewControllers.contains(where: { $0 === self }) != true else { return }
        NowPlaying.shared.clear(channel.id)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        view.window?.windowScene?.title = nil
        cancelReviewWatchSuccess()
        applySwipeBack(enabled: false)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        if navigationController?.topViewController !== self {
            navigationController?.setToolbarHidden(true, animated: false)
        }
        if isMovingFromParent {
            (tabBarController as? RootTabBarController)?.endPlayback()
            WatchOffer.shared.offerIfDue(afterLeaving: self)
        }
        eventsPoller.stop()
        liveStatsPoller.stop()
        eventCard.pause()
    }

    /// Credits a review-prompt success once this visit has stayed on a confirmed live stream
    /// continuously for `ReviewPrompt.continuousWatchSecondsForSuccess`; leaving before then, or
    /// never getting a positive live confirmation (an offline channel, or a run of failed polls),
    /// earns nothing. The same stretch counts the stream as watched for ``WatchOffer``, once per
    /// visit however often the viewer steps away to the channel's videos and back.
    private func scheduleReviewWatchSuccess() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hasConfirmedLiveStream, !self.isStreamOffline else { return }
            ReviewPrompt.recordStreamWatched(in: self.view.window?.windowScene)
            guard !self.hasCountedWatch else { return }
            self.hasCountedWatch = true
            WatchOffer.shared.noteStreamWatched(isMember: SupporterStore.shared.isSupporter)
        }
        reviewWatchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + ReviewPrompt.continuousWatchSecondsForSuccess, execute: work)
    }

    private func cancelReviewWatchSuccess() {
        reviewWatchWork?.cancel()
        reviewWatchWork = nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        #if DEBUG
        let started = CFAbsoluteTimeGetCurrent()
        #endif
        view.backgroundColor = Theme.background
        title = channel.broadcasterName
        navigationItem.largeTitleDisplayMode = .never
        setUpPlayerChrome()
        mode.chatOnly = store.current.chatOnly ?? false
        updateChatOnlyButton()
        updateFavoriteButton()
        observeFavorites()
        setUpLayout()
        applyScreenBar()
        VerticalBar.observe(self) { $0.applyScreenBar() }
        loadChildren()
        loadStreamInfo()
        observeAuth()
        setUpEventCard()
        WatchHistoryStore.shared.record(id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName)
        #if DEBUG
        applyScreenshotPose()
        MidgarLog.info("channel page built in \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms", category: .playback)
        #endif
    }

    private func setUpEventCard() {
        eventBackdrop.backgroundColor = Theme.background
        eventBackdrop.translatesAutoresizingMaskIntoConstraints = false
        eventBackdrop.isHidden = true
        chatContainer.addSubview(eventBackdrop)
        eventCard.translatesAutoresizingMaskIntoConstraints = false
        eventCard.isHidden = true
        eventCard.onDismiss = { [weak self] in
            guard let self else { return }
            self.dismissedEventID = self.currentEventID
            self.eventCard.update(.empty)
            self.view.setNeedsLayout()
        }
        chatContainer.addSubview(eventCard)
        NSLayoutConstraint.activate([
            eventCard.topAnchor.constraint(equalTo: chatContainer.safeAreaLayoutGuide.topAnchor, constant: 8),
            eventCard.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor, constant: 8),
            eventCard.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor, constant: -8),
            eventBackdrop.topAnchor.constraint(equalTo: chatContainer.topAnchor),
            eventBackdrop.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            eventBackdrop.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),
            eventBackdrop.bottomAnchor.constraint(equalTo: eventCard.bottomAnchor, constant: 8)
        ])
        eventsPoller.events
            .receive(on: DispatchQueue.main)
            .sink { [weak self] events in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let id = events.prediction?.id ?? events.poll?.id
                    self.currentEventID = id
                    if let id, id == self.dismissedEventID {
                        self.eventCardHasContent = false
                        self.eventCard.update(.empty)
                        self.eventBackdrop.isHidden = true
                        return
                    }
                    self.eventCardHasContent = id != nil
                    self.eventCard.update(events)
                    self.chatContainer.bringSubviewToFront(self.eventCard)
                    self.view.setNeedsLayout()
                }
            }
            .store(in: &cancellables)
    }

    private var avatarURL: URL?

    private func loadStreamInfo() {
        infoView.configure(channel: channel)
        miniPlayer.configure(name: channel.broadcasterName, title: channel.title)
        videoController?.setNowPlayingMetadata(title: channel.title, channelName: channel.broadcasterName)
        gameToOpen = channel.gameName.isEmpty ? nil : GameCategory(id: channel.gameID, name: channel.gameName, boxArtURLTemplate: "")
        infoView.onTapGame = { [weak self] in
            guard let self, let game = self.gameToOpen else { return }
            self.navigationController?.pushViewController(TopViewController(mode: .game(game), api: AppContainer.shared.api), animated: true)
        }
        observeLiveStats()
        Task { [weak self] in
            guard let self else { return }
            let user = try? await AppContainer.shared.api.users(ids: [self.channel.id]).first
            self.avatarURL = user?.profileImageURL
            if let user {
                self.aboutView.configure(user: user)
                self.updateAboutVisibility()
            }
            if let stream = try? await AppContainer.shared.api.streams(userIDs: [self.channel.id]).first {
                self.applyLiveStream(stream)
            } else {
                self.applyMetadata(title: self.channel.title)
            }
            if let avatarURL = self.avatarURL,
               let image = await ImageLoader.shared.image(for: avatarURL, targetScale: 2.0) {
                self.miniPlayer.setAvatar(image)
                self.aboutView.setAvatar(image)
            }
        }
    }

    private func observeLiveStats() {
        liveStatsPoller.status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch status {
                    case .live(let stream): self.applyLiveStream(stream)
                    case .offline: self.applyOffline()
                    }
                }
            }
            .store(in: &cancellables)
    }

    private var isStreamOffline = false
    private var hasConfirmedLiveStream = false
    private var lastAppliedTitle: String?

    private func applyLiveStream(_ stream: LiveStream) {
        isStreamOffline = false
        hasConfirmedLiveStream = true
        infoView.configure(stream: stream)
        if !stream.gameName.isEmpty {
            gameToOpen = GameCategory(id: stream.gameID, name: stream.gameName, boxArtURLTemplate: "")
        }
        guard lastAppliedTitle != stream.title else { return }
        lastAppliedTitle = stream.title
        applyMetadata(title: stream.title)
    }

    private func applyOffline() {
        guard !isStreamOffline else { return }
        isStreamOffline = true
        gameToOpen = nil
        lastAppliedTitle = nil
        infoView.setOffline()
        applyMetadata(title: channel.title)
    }

    private func applyMetadata(title: String) {
        miniPlayer.configure(name: channel.broadcasterName, title: title)
        videoController?.setNowPlayingMetadata(
            title: title,
            channelName: channel.broadcasterName,
            avatarURL: avatarURL
        )
    }

    @objc private func toggleChatOnly() {
        setChatOnly(!mode.chatOnly)
    }

    private func updateChatOnlyButton() {
        let showingChatOnly = mode.chatOnly
        chatOnlyItem.image = UIImage(systemName: showingChatOnly ? "tv" : "bubble.left.and.bubble.right")
        chatOnlyItem.title = showingChatOnly
            ? String(localized: "Show video")
            : String(localized: "Chat only")
        chatOnlyItem.accessibilityLabel = showingChatOnly
            ? String(localized: "Show Video")
            : String(localized: "Chat Only")
        playerChrome.setShowingChatOnly(showingChatOnly)
    }

    /// Chat only hides the video and stops the stream, except on a TV that has the picture through AirPlay or a mirrored
    /// screen: that one plays on, in video even if audio played alone before, and the mini player stands in for it.
    func setChatOnly(_ on: Bool) {
        guard on != mode.chatOnly else { return }
        prefersFullscreen = false
        Haptics.selection(store)
        mode.chatOnly = on
        store.update { $0.chatOnly = on }
        updateChatOnlyButton()
        if mode.audioOnly {
            if on, !mode.streamPlays {
                videoController?.exitAudioOnlyKeepingPlayerVariant()
            } else {
                videoController?.setAudioOnly(false)
            }
        }
        videoController?.setStreamActive(mode.streamPlays)
        applyLayout()
    }

    /// A TV taking the picture gets the video, even from audio only, and keeps it through chat only; losing it while the
    /// page shows only chat stops the stream, as chat only does on this device.
    private func applyExternalRoute(_ route: ExternalRoute?) {
        guard route != mode.externalRoute else { return }
        mode.externalRoute = route
        if route != nil, mode.audioOnly { videoController?.setAudioOnly(false) }
        if mode.chatOnly { videoController?.setStreamActive(mode.streamPlays) }
        applyLayout()
    }

    private func observeAuth() {
        auth.statePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated { self?.handleAuthChange(state) }
            }
            .store(in: &cancellables)
    }

    private func handleAuthChange(_ state: AuthState) {
        let user: AuthenticatedUser?
        switch state {
        case .anonymous: user = nil
        case .authenticated(let authed): user = authed
        }
        guard let current = chatLoggedIn, current != (user != nil) else { return }
        reattachChat(user: user)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.applyLayout(for: size)
        })
    }

    /// Window resizes on iPad do not all arrive as transitions, so the arrangement is also
    /// rechecked whenever the page lays out at a size that calls for a different one.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateAboutVisibility()
        updateEventOverlayOrder()
        guard !isApplyingLayout, appliedLayout != nil, layoutState(for: view.bounds.size) != appliedLayout else { return }
        applyLayout(for: view.bounds.size)
    }

    /// The poll or prediction card floats over the chat's top edge on an opaque strip, so a line
    /// of chat is never half hidden above it. A chat column too short to keep reading under the
    /// card goes without it: the conversation outranks the poll. The chat itself is attached after
    /// this page is built, so the card is put back on top on every pass.
    private func updateEventOverlayOrder() {
        let hasRoom = chatContainer.bounds.height >= Self.minimumChatForEventCard
        let shown = eventCardHasContent && hasRoom
        eventCard.isHidden = !shown
        eventBackdrop.isHidden = !shown
        guard shown else { return }
        chatContainer.bringSubviewToFront(eventBackdrop)
        chatContainer.bringSubviewToFront(eventCard)
    }

    /// The About card appears only when the side-by-side layout leaves room for all of it under
    /// the stream details; it never takes height from the video.
    private func updateAboutVisibility() {
        let width = mainColumn.bounds.width
        var fits = false
        if currentLayout.arrangement == .sideBySide, aboutView.hasContent, width > 0 {
            let target = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
            let info = infoView.systemLayoutSizeFitting(target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            let about = aboutView.systemLayoutSizeFitting(target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            let video = mode.showsVideo ? width * 9 / 16 : 0
            let bar = miniPlayer.superview === mainColumn ? miniPlayer.bounds.height : 0
            fits = video + bar + info + about <= mainColumn.bounds.height
        }
        if aboutView.isHidden == fits {
            aboutView.isHidden = !fits
        }
    }

    /// A phone-sized window keeps the phone rule: portrait stacks video over chat, landscape goes
    /// fullscreen. Windows with room for it (every iPad window, the inner display of a foldable
    /// phone) get video beside a chat column once they are wide enough, and go fullscreen only when
    /// asked. A partly folded device adds the fold to the state, so the columns divide on it.
    private func layoutState(for size: CGSize) -> LayoutState {
        let landscape = size.width > size.height
        if !OrientationCoordinator.usesTabletLayout(for: size) {
            let immersive = landscape && mode.showsVideo
            let chrome = mode.showsVideo && !immersive
            return LayoutState(
                arrangement: immersive ? .immersive : .stacked,
                showsInfo: !landscape && mode.showsVideo,
                hidesNavigationBar: immersive || chrome,
                hidesSystemChrome: landscape,
                showsOverlayBackButton: landscape || navigationController == nil,
                centersChatColumn: false,
                fold: nil,
                showsPlayerChrome: chrome
            )
        }
        let fold = isViewLoaded ? Fold.region(in: view) : nil
        let arrangement: Arrangement
        var automaticFullscreen = false
        let detailsBesideChat = mode.chatOnly && !mode.audioOnly && fold.map(Self.isVertical) == true
            && landscape && size.width >= Self.sideBySideMinimumWidth
        if detailsBesideChat {
            arrangement = .sideBySide
        } else if !mode.showsVideo {
            arrangement = .stacked
        } else if prefersFullscreen {
            arrangement = .immersive
        } else if landscape, size.width >= Self.sideBySideMinimumWidth {
            arrangement = .sideBySide
        } else if landscape {
            arrangement = .immersive
            automaticFullscreen = true
        } else {
            arrangement = .stacked
        }
        var foldInUse: FoldRegion?
        switch (fold, arrangement) {
        case (.vertical?, .sideBySide), (.horizontal?, .stacked): foldInUse = fold
        default: foldInUse = nil
        }
        return LayoutState(
            arrangement: arrangement,
            showsInfo: (mode.showsVideo || detailsBesideChat) && arrangement != .immersive,
            hidesNavigationBar: arrangement == .immersive || (arrangement == .stacked && mode.showsVideo),
            hidesSystemChrome: arrangement == .immersive,
            showsOverlayBackButton: automaticFullscreen || navigationController == nil,
            centersChatColumn: !mode.showsVideo && size.width > Self.chatColumnMaximumWidth + 40 && foldInUse == nil,
            fold: foldInUse,
            showsPlayerChrome: arrangement == .stacked && mode.showsVideo
        )
    }

    /// With the video stacked above the chat, writing a message folds the stream details away so the chat keeps a
    /// few lines in view above the keyboard.
    private func composingCollapsesInfo(_ state: LayoutState) -> Bool {
        isChatComposing && state.arrangement == .stacked
    }

    private static func isVertical(_ fold: FoldRegion) -> Bool {
        if case .vertical = fold { return true }
        return false
    }

    private func setUpLayout() {
        containerStack.translatesAutoresizingMaskIntoConstraints = false
        containerStack.alignment = .fill
        containerStack.distribution = .fill
        view.addSubview(containerStack)

        videoContainer.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.backgroundColor = .black
        chatContainer.translatesAutoresizingMaskIntoConstraints = false
        chatContainer.backgroundColor = Theme.background
        infoView.setContentCompressionResistancePriority(.required, for: .vertical)
        mainSpacer.setContentHuggingPriority(UILayoutPriority(1), for: .vertical)
        mainSpacer.isHidden = true
        foldGap.translatesAutoresizingMaskIntoConstraints = false
        foldGap.isHidden = true
        foldGapHeight = foldGap.heightAnchor.constraint(equalToConstant: 0)
        foldGapHeight.isActive = true

        mainColumn.axis = .vertical
        mainColumn.alignment = .fill
        mainColumn.distribution = .fill
        mainColumn.addArrangedSubview(videoContainer)
        mainColumn.addArrangedSubview(foldGap)
        mainColumn.addArrangedSubview(infoView)
        mainColumn.addArrangedSubview(aboutView)
        mainColumn.addArrangedSubview(mainSpacer)
        aboutView.isHidden = true
        aboutView.onShowVideos = { [weak self] in
            self?.showVideos()
        }

        containerStack.addArrangedSubview(mainColumn)
        containerStack.addArrangedSubview(chatContainer)

        videoContainer.addSubview(playerChrome)
        NSLayoutConstraint.activate([
            playerChrome.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            playerChrome.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            playerChrome.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor)
        ])

        dividerHandle.translatesAutoresizingMaskIntoConstraints = false
        dividerHandle.addGestureRecognizer(dividerPan)
        dividerHandle.onAccessibilityAdjust = { [weak self] delta in
            self?.adjustChatColumn(by: delta)
        }

        chatOverlay.addGestureRecognizer(chatOverlayDoubleTap)

        let safeArea = view.safeAreaLayoutGuide
        edgeConstraints = [
            containerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            containerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ]
        safeAreaEdgeConstraints = [
            containerStack.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            containerStack.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor)
        ]
        let fullWidth = containerStack.widthAnchor.constraint(equalTo: safeArea.widthAnchor)
        fullWidth.priority = .defaultHigh
        centeredColumnConstraints = [
            containerStack.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
            containerStack.widthAnchor.constraint(lessThanOrEqualToConstant: Self.chatColumnMaximumWidth),
            containerStack.widthAnchor.constraint(lessThanOrEqualTo: safeArea.widthAnchor),
            fullWidth
        ]
        NSLayoutConstraint.activate([
            containerStack.topAnchor.constraint(equalTo: safeArea.topAnchor),
            containerStack.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        Fold.relayout(view)
        applyLayout()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        refreshFoldInsets()
    }

    /// The fold's columns are measured before the bar's inset arrives on the display move, so the
    /// chat column and the crease are measured again against the safe area the window really has.
    private func refreshFoldInsets() {
        guard case .vertical(let minX, let maxX)? = currentLayout.fold else { return }
        let insets = view.safeAreaInsets
        guard view.bounds.width > 0 else { return }
        let chatWidth = view.bounds.width - insets.right - maxX
        guard chatWidth >= Self.minimumFoldColumn, minX - insets.left >= Self.minimumFoldColumn else { return }
        containerStack.spacing = maxX - minX
        chatWidthConstraint?.constant = chatWidth
        view.setNeedsLayout()
    }

    private func applyLayout(for size: CGSize? = nil) {
        let size = size ?? view.bounds.size
        let state = layoutState(for: size)
        isApplyingLayout = true
        defer { isApplyingLayout = false }
        appliedLayout = state

        navigationController?.setNavigationBarHidden(state.hidesNavigationBar, animated: true)
        applySwipeBack(enabled: state.hidesNavigationBar)
        videoController?.setBackButtonHidden(!state.showsOverlayBackButton)
        playerChrome.isHidden = !state.showsPlayerChrome
        playerChrome.setVisible(videoController?.overlay.controlsVisible ?? true, animated: false)
        videoController?.setTopInset(state.showsPlayerChrome ? PlayerChromeView.bandHeight : 0)
        miniPlayer.setExternalRoute(mode.externalRoute)
        miniPlayer.place(atTopOf: state.arrangement == .sideBySide ? mainColumn : containerStack, shown: mode.showsMiniPlayer)
        videoContainer.isHidden = !mode.showsVideo
        infoView.isHidden = !state.showsInfo || composingCollapsesInfo(state)
        infoView.alpha = infoView.isHidden ? 0 : 1
        if state.arrangement != .sideBySide { aboutView.isHidden = true }
        mainSpacer.isHidden = state.arrangement != .sideBySide
        mainColumn.isHidden = !mode.showsVideo && state.arrangement != .sideBySide
        containerStack.axis = state.arrangement == .stacked ? .vertical : .horizontal

        applyContainerEdges(state)
        applyVideoSizing(state)
        applyChatColumn(state, width: size.width)
        applyFold(state)
        applyImmersive(state.arrangement == .immersive)
        let tabBar = tabBarController as? RootTabBarController
        if state.arrangement == .sideBySide {
            tabBar?.endPlayback()
        } else {
            tabBar?.beginPlayback()
        }
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        view.layoutIfNeeded()
    }

    /// Content keeps clear of the sidebar, window controls and a foldable phone's side bar through
    /// the safe area; fullscreen video runs edge to edge; chat alone on a wide window is centered
    /// at a readable width.
    private func applyContainerEdges(_ state: LayoutState) {
        NSLayoutConstraint.deactivate(edgeConstraints + safeAreaEdgeConstraints + centeredColumnConstraints)
        if state.centersChatColumn {
            NSLayoutConstraint.activate(centeredColumnConstraints)
        } else if state.arrangement != .immersive {
            NSLayoutConstraint.activate(safeAreaEdgeConstraints)
        } else {
            NSLayoutConstraint.activate(edgeConstraints)
        }
    }

    /// Stacked, the video is exactly 16:9 across the width. Beside the chat column it may give
    /// up height so the stream details below it stay on screen; the player letterboxes.
    private func applyVideoSizing(_ state: LayoutState) {
        videoContainer.removeConstraints(videoAspectConstraints)
        videoAspectConstraints = []
        guard mode.showsVideo, state.arrangement != .immersive else { return }
        let aspect = videoContainer.heightAnchor.constraint(equalTo: videoContainer.widthAnchor, multiplier: 9.0 / 16.0)
        aspect.priority = state.arrangement == .sideBySide || state.fold != nil ? UILayoutPriority(740) : .required
        aspect.isActive = true
        videoAspectConstraints = [aspect]
    }

    /// Divides the page on the fold. Beside a vertical fold the video column ends where the fold
    /// begins and the chat column starts where it ends, so nothing sits on the crease. Above a
    /// horizontal fold the video keeps to the top region and everything under it, the stream
    /// details, chat and the message field, starts below the crease.
    private func applyFold(_ state: LayoutState) {
        foldGapHeight.constant = 0
        foldGap.isHidden = true
        containerStack.spacing = 0
        videoHeightConstraint?.isActive = false
        videoHeightConstraint = nil
        guard let fold = state.fold else { return }
        let insets = view.safeAreaInsets
        switch fold {
        case .vertical(let minX, let maxX):
            let chatWidth = view.bounds.width - insets.right - maxX
            guard chatWidth >= Self.minimumFoldColumn, minX - insets.left >= Self.minimumFoldColumn else { return }
            containerStack.spacing = maxX - minX
            chatWidthConstraint?.constant = chatWidth
            removeDivider()
        case .horizontal(let minY, let maxY):
            guard mode.showsVideo else { return }
            let available = minY - insets.top
            guard available >= Self.minimumFoldColumn / 2 else { return }
            let width = view.bounds.width - insets.left - insets.right
            let videoHeight = min(width * 9.0 / 16.0, available)
            let cap = videoContainer.heightAnchor.constraint(lessThanOrEqualToConstant: available)
            cap.isActive = true
            videoHeightConstraint = cap
            foldGapHeight.constant = max(0, maxY - (insets.top + videoHeight))
            foldGap.isHidden = false
        }
    }

    private func applyChatColumn(_ state: LayoutState, width: CGFloat) {
        chatWidthConstraint?.isActive = false
        chatWidthConstraint = nil
        guard state.arrangement == .sideBySide else {
            removeDivider()
            return
        }
        let constraint = chatContainer.widthAnchor.constraint(equalToConstant: clampedChatWidth(chatColumnWidth, windowWidth: width))
        constraint.isActive = true
        chatWidthConstraint = constraint
        installDivider()
    }

    /// The chat column starts near a third of the window, and whatever width the reader drags
    /// it to is kept for the next channel, within bounds that leave the video usable.
    private func clampedChatWidth(_ proposed: CGFloat, windowWidth: CGFloat) -> CGFloat {
        let preferred = proposed > 0 ? proposed : windowWidth * 0.3
        let maximum = max(280, min(560, windowWidth - 320))
        return min(maximum, max(280, preferred))
    }

    /// Collapses the video area to the mini player (chat fills the screen) or
    /// restores the full video layout. Session-only: the layout is forced vertical
    /// while audio-only so chat stays primary in both orientations.
    private func applyAudioOnly(_ on: Bool) {
        guard on != mode.audioOnly else { return }
        prefersFullscreen = false
        mode.audioOnly = on
        Haptics.selection(store)
        applyLayout()
    }

    private var videoAspectConstraints: [NSLayoutConstraint] = []

    private func installDivider() {
        guard dividerHandle.superview == nil else { return }
        view.addSubview(dividerHandle)
        NSLayoutConstraint.activate([
            dividerHandle.topAnchor.constraint(equalTo: containerStack.topAnchor),
            dividerHandle.bottomAnchor.constraint(equalTo: containerStack.bottomAnchor),
            dividerHandle.centerXAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            dividerHandle.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth)
        ])
    }

    private func removeDivider() {
        dividerHandle.removeFromSuperview()
    }

    @objc private func handleDividerPan(_ recognizer: UIPanGestureRecognizer) {
        guard currentLayout.arrangement == .sideBySide, let constraint = chatWidthConstraint else { return }
        switch recognizer.state {
        case .began:
            dividerStartWidth = constraint.constant
            dividerHandle.setDragging(true)
        case .changed:
            let proposed = dividerStartWidth - recognizer.translation(in: view).x
            constraint.constant = clampedChatWidth(proposed, windowWidth: view.bounds.width)
            view.layoutIfNeeded()
        default:
            dividerHandle.setDragging(false)
            chatColumnWidth = constraint.constant
            UserDefaults.standard.set(Double(chatColumnWidth), forKey: Self.chatColumnWidthKey)
        }
    }

    private func adjustChatColumn(by delta: CGFloat) {
        guard let constraint = chatWidthConstraint else { return }
        constraint.constant = clampedChatWidth(constraint.constant + delta, windowWidth: view.bounds.width)
        chatColumnWidth = constraint.constant
        UserDefaults.standard.set(Double(chatColumnWidth), forKey: Self.chatColumnWidthKey)
        UIView.animate(withDuration: 0.2) { self.view.layoutIfNeeded() }
    }

    /// iPad fullscreen: the video takes the whole window and chat floats over it on demand.
    /// The phone reaches fullscreen by turning to landscape instead.
    func toggleFullscreen() {
        guard OrientationCoordinator.usesTabletLayout(for: view.bounds.size), mode.showsVideo else { return }
        prefersFullscreen.toggle()
        Haptics.selection(store)
        let animations = { self.applyLayout() }
        if Motion.reduced {
            animations()
        } else {
            UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut], animations: animations)
        }
    }

    var isFullscreen: Bool { isVideoFullscreen }

    var isFullscreenChatVisible: Bool { isVideoFullscreen && !fullscreenChatHidden }

    func exitFullscreen() {
        guard prefersFullscreen else { return }
        toggleFullscreen()
    }

    private func applyImmersive(_ immersive: Bool) {
        videoController?.setImmersiveState(immersive)
        guard immersive != isVideoFullscreen, let chat = chatController else { return }
        isVideoFullscreen = immersive
        if immersive {
            installChatOverlay(chat: chat)
        } else {
            removeChatOverlay(chat: chat)
        }
    }

    private var fullscreenChatHidden = false

    @objc private func handleOverlayDoubleTap() {
        toggleFullscreenChat()
    }

    func toggleFullscreenChat() {
        guard isVideoFullscreen else { return }
        fullscreenChatHidden.toggle()
        if fullscreenChatHidden { chatController?.endComposing() }
        chatOverlay.isUserInteractionEnabled = !fullscreenChatHidden
        Haptics.impact(.light)
        UIView.animate(withDuration: 0.25) {
            self.chatOverlay.alpha = self.fullscreenChatHidden ? 0 : 1
        }
    }

    /// Fullscreen chat floats over the right of the video. The phone shows it at once, since
    /// turning sideways is how phone viewers watch with chat; an iPad asked for fullscreen
    /// shows the video alone until chat is called up.
    private func installChatOverlay(chat: ChatViewController) {
        chatContainer.isHidden = true
        fullscreenChatHidden = OrientationCoordinator.usesTabletLayout(for: view.bounds.size)
        chatOverlay.alpha = fullscreenChatHidden ? 0 : 1
        chatOverlay.isUserInteractionEnabled = !fullscreenChatHidden
        chatOverlay.translatesAutoresizingMaskIntoConstraints = false
        chatOverlay.backgroundColor = Theme.background.withAlphaComponent(0.35)
        videoContainer.addSubview(chatOverlay)
        chat.view.removeFromSuperview()
        chatOverlay.addSubview(chat.view)
        let preferredWidth = chatOverlay.widthAnchor.constraint(equalTo: videoContainer.widthAnchor, multiplier: 0.34)
        preferredWidth.priority = .defaultHigh
        let roomyWidth = chatOverlay.widthAnchor.constraint(greaterThanOrEqualToConstant: 300)
        roomyWidth.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            chatOverlay.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            chatOverlay.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor),
            chatOverlay.trailingAnchor.constraint(equalTo: videoContainer.safeAreaLayoutGuide.trailingAnchor),
            preferredWidth,
            roomyWidth,
            chatOverlay.widthAnchor.constraint(lessThanOrEqualTo: videoContainer.widthAnchor, multiplier: 0.45),
            chat.view.topAnchor.constraint(equalTo: chatOverlay.topAnchor),
            chat.view.leadingAnchor.constraint(equalTo: chatOverlay.leadingAnchor),
            chat.view.trailingAnchor.constraint(equalTo: chatOverlay.trailingAnchor),
            chat.view.bottomAnchor.constraint(equalTo: chatOverlay.bottomAnchor)
        ])
    }

    private func removeChatOverlay(chat: ChatViewController) {
        chat.view.removeFromSuperview()
        chatOverlay.removeFromSuperview()
        chatContainer.isHidden = false
        chatContainer.addSubview(chat.view)
        NSLayoutConstraint.activate([
            chat.view.topAnchor.constraint(equalTo: chatContainer.topAnchor),
            chat.view.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            chat.view.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),
            chat.view.bottomAnchor.constraint(equalTo: chatContainer.bottomAnchor)
        ])
    }

    private func loadChildren() {
        let video = VideoViewController(source: .live(login: channel.broadcasterLogin), active: mode.streamPlays)
        video.onDoubleTapToggleChat = { [weak self] in
            self?.toggleFullscreenChat()
        }
        video.onAudioOnlyChanged = { [weak self] on in
            self?.applyAudioOnly(on)
        }
        video.onPlaybackStateChanged = { [weak self] playing in
            self?.miniPlayer.setPlaying(playing)
        }
        video.onExternalRouteChanged = { [weak self] route in
            self?.applyExternalRoute(route)
        }
        video.onToggleFullscreen = { [weak self] in
            self?.toggleFullscreen()
        }
        video.onControlsVisibilityChanged = { [weak self] visible in
            self?.playerChrome.setVisible(visible)
        }
        video.hostImmersiveState = { [weak self] in
            self?.isVideoFullscreen ?? false
        }
        miniPlayer.onPlayPause = { [weak self] in
            self?.videoController?.togglePlayPause()
        }
        miniPlayer.onRestoreVideo = { [weak self] in
            guard let self else { return }
            if self.mode.audioOnly {
                self.videoController?.setAudioOnly(false)
            } else {
                self.setChatOnly(false)
            }
        }
        addChild(video)
        video.view.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.insertSubview(video.view, belowSubview: playerChrome)
        NSLayoutConstraint.activate([
            video.view.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            video.view.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            video.view.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            video.view.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor)
        ])
        video.didMove(toParent: self)
        videoController = video
        video.setBackButtonHidden(!currentLayout.showsOverlayBackButton)
        video.setTopInset(currentLayout.showsPlayerChrome ? PlayerChromeView.bandHeight : 0)

        Task { [weak self] in
            guard let self else { return }
            let user = await self.auth.currentUser()
            #if DEBUG
            self.attachChat(user: user ?? Self.posedChatUser)
            #else
            self.attachChat(user: user)
            #endif
        }
    }

    private func attachChat(user: AuthenticatedUser?) {
        let loggedIn = user != nil
        let room = AppContainer.shared.makeChatRoom(channel: channel, loggedIn: loggedIn)
        let viewModel = ChatViewModel(room: room, currentUserLogin: user?.login)
        let chat = ChatViewController(viewModel: viewModel, isAnonymous: !loggedIn, currentUserLogin: user?.login, broadcasterLogin: channel.broadcasterLogin)
        chat.delegate = self
        addChild(chat)
        chat.view.translatesAutoresizingMaskIntoConstraints = false
        chatContainer.addSubview(chat.view)
        NSLayoutConstraint.activate([
            chat.view.topAnchor.constraint(equalTo: chatContainer.topAnchor),
            chat.view.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            chat.view.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),
            chat.view.bottomAnchor.constraint(equalTo: chatContainer.bottomAnchor)
        ])
        chat.didMove(toParent: self)
        chatController = chat
        chatLoggedIn = loggedIn
        applyImmersive(currentLayout.arrangement == .immersive)
    }

    private func reattachChat(user: AuthenticatedUser?) {
        if isVideoFullscreen {
            isVideoFullscreen = false
            chatOverlay.removeFromSuperview()
            chatContainer.isHidden = false
        }
        if let existing = chatController {
            existing.endSession()
            existing.willMove(toParent: nil)
            existing.view.removeFromSuperview()
            existing.removeFromParent()
            chatController = nil
        }
        attachChat(user: user)
    }
}

extension ChannelViewController: ChatViewControllerDelegate {
    func chatViewController(_ controller: ChatViewController, didTapUsername user: ChatUser) {
        Haptics.selection()
        let profile = ProfileSheetViewController(login: user.login, navigator: navigationController)
        SheetShape.prepare(profile, from: self)
        present(profile, animated: true)
    }

    func chatViewController(_ controller: ChatViewController, didTapEmote emote: Emote) {
        MidgarLog.debug("Tapped emote \(emote.name)", category: .ui)
    }

    func chatViewController(_ controller: ChatViewController, didTapLink url: URL) {
        openWebLink(url)
    }

    func chatViewController(_ controller: ChatViewController, didRequestReplyTo message: ChatMessage) {
        controller.beginReply(to: message)
    }

    func chatViewControllerWillCompose(_ controller: ChatViewController) {
        videoController?.setPictureInPictureSuspended(true)
    }

    func chatViewController(_ controller: ChatViewController, isComposing: Bool) {
        guard isComposing != isChatComposing else { return }
        isChatComposing = isComposing
        if !isComposing { videoController?.setPictureInPictureSuspended(false) }
        let state = currentLayout
        let hidesInfo = !state.showsInfo || composingCollapsesInfo(state)
        let changes = {
            self.infoView.isHidden = hidesInfo
            self.infoView.alpha = hidesInfo ? 0 : 1
            self.eventCard.alpha = isComposing ? 0 : 1
            self.view.layoutIfNeeded()
        }
        eventCard.isUserInteractionEnabled = !isComposing
        guard !Motion.reduced else {
            changes()
            return
        }
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
    }

    func chatViewControllerDidRequestLogin(_ controller: ChatViewController) {
        guard let anchor = view.window else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.auth.login(presentationAnchor: anchor)
                LiveAlertsPrompt.offerAfterSignIn(from: self)
            } catch {
                MidgarLog.notice("channel chat login failed: \(error)", category: .auth)
            }
        }
    }
}

extension ChannelViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController else { return false }
        return navigationController.viewControllers.count > 1 && !navigationController.isBeingDismissed
    }
}
