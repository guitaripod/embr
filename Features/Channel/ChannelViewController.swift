import UIKit
import AuthenticationServices
import Combine
import EmbrCore
import MidgarCommerce
import MidgarCore

@MainActor
final class ChannelViewController: UIViewController {
    let channel: ChannelInfo
    var channelLogin: String { channel.broadcasterLogin }
    var spokenLanguageLabel: String { channel.language }
    let auth: AuthService
    let store: SettingsStore

    private(set) var chatController: ChatViewController?
    private(set) var videoController: VideoViewController?
    private var chatLoggedIn: Bool?
    var mode = ChannelPlaybackMode()
    let miniPlayer = MiniPlayerBarView()
    var cancellables = Set<AnyCancellable>()
    private var clipsSuppressed = false
    /// The chat that went along with the stream while it floated, until this page shows it again.
    private var chatTakenBack: PlaybackSession.Chat?
    private var hasLeft = false

    lazy var screenBar = ScreenBar(controller: self)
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

    private lazy var chattersItem = UIBarButtonItem(
        title: String(localized: "In Chat"),
        image: UIImage(systemName: "person.2"),
        primaryAction: UIAction { [weak self] _ in self?.chatController?.presentChatters() }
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
        if added {
            ReviewPrompt.note(.minor(.keep), from: self)
        }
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
        screenBar.set([chatOnlyItem, chattersItem, videosItem, favoriteItem])
        screenBar.setKeyboardDismiss(true)
        playerChrome.setShowsActions(!VerticalBar.isPresent(in: traitCollection))
    }

    /// Wears a look the viewer picked to try in their own chat (D60): put on when it is picked with this page behind the
    /// fitting room, its theme and accent drawn on this page until the visit ends.
    private func observeLookTaste() {
        LookTasteStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                if self.view.window != nil { LookTasteStore.shared.visitBegan(self) }
                self.applyWornLook()
            }
            .store(in: &cancellables)
        applyWornLook()
    }

    private func applyWornLook() {
        if let worn = LookTasteStore.shared.worn {
            traitOverrides[SupporterThemeTrait.self] = worn.theme
            view.tintColor = worn.accent.color
        } else if traitOverrides.contains(SupporterThemeTrait.self) {
            traitOverrides.remove(SupporterThemeTrait.self)
            view.tintColor = nil
        }
    }

    private func observeFavorites() {
        FavoritesStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateFavoriteButton() }
            }
            .store(in: &cancellables)
    }

    /// The clips feed silences every live stream under it, this page's own included: it stays in the
    /// stack and keeps decoding while the feed is pushed on top.
    private func observeClipSuppression() {
        clipsSuppressed = PlaybackSession.shared.isSuppressedForClips
        PlaybackSession.shared.suppression
            .receive(on: DispatchQueue.main)
            .sink { [weak self] suppressed in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.clipsSuppressed = suppressed
                    self.videoController?.setSuppressedMute(suppressed)
                }
            }
            .store(in: &cancellables)
    }

    /// The chrome over the picture stands in for the bar this page hides while the video has the top
    /// of the screen: the way back, the channel's name and the page's own rooms. A long press on a
    /// button offers that button's quicker routes, so the three controls carry the channel's whole
    /// menu without a fourth button.
    private func setUpPlayerChrome() {
        playerChrome.titleText = channel.broadcasterName
        playerChrome.onBack = { [weak self] in self?.goBack() }
        playerChrome.onFavorite = { [weak self] in self?.toggleFavorite() }
        playerChrome.onVideos = { [weak self] in self?.showVideos() }
        playerChrome.onChatOnly = { [weak self] in self?.toggleChatOnly() }
        playerChrome.favoriteMenu = { [weak self] in
            guard let self else { return nil }
            return ChannelActions.menu(
                login: channel.broadcasterLogin,
                broadcasterID: channel.id,
                name: channel.broadcasterName,
                from: self
            )
        }
        playerChrome.videosMenu = { [weak self] in self?.videosMenu() }
        playerChrome.chatMenu = { [weak self] in self?.chatMenu() }
        playerChrome.onMenuPresented = { [weak self] presented in
            self?.videoController?.overlay.holdControls(presented)
        }
    }

    private func videosMenu() -> UIMenu {
        let routes: [(String, String, ChannelVideosViewController.Section)] = [
            (String(localized: "Videos"), "film.stack", .videos),
            (String(localized: "Clips"), "scissors", .clips),
            (String(localized: "Schedule"), "calendar", .schedule)
        ]
        return UIMenu(children: routes.map { title, symbol, section in
            UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in
                self?.openVideos(section: section)
            }
        })
    }

    /// Chat alone or audio alone both empty the player's face, so the menu says which one is on and
    /// leaves full screen to the windows that have it.
    private func chatMenu() -> UIMenu {
        var items: [UIMenuElement] = [
            UIAction(title: String(localized: "In Chat"), image: UIImage(systemName: "person.2")) { [weak self] _ in
                self?.chatController?.presentChatters()
            },
            UIAction(
                title: mode.chatOnly ? String(localized: "Show Video") : String(localized: "Chat Only"),
                image: UIImage(systemName: mode.chatOnly ? "tv" : "bubble.left.and.bubble.right"),
                state: mode.chatOnly ? .on : .off
            ) { [weak self] _ in
                self?.setChatOnly(!(self?.mode.chatOnly ?? false))
            },
            UIAction(
                title: mode.audioOnly ? String(localized: "Show Video") : String(localized: "Audio Only"),
                image: UIImage(systemName: mode.audioOnly ? "tv" : "speaker.wave.2"),
                state: mode.audioOnly ? .on : .off
            ) { [weak self] _ in
                self?.setAudioOnly(!(self?.mode.audioOnly ?? false))
            }
        ]
        if mode.showsVideo, OrientationCoordinator.usesTabletLayout(for: view.bounds.size) {
            items.append(UIAction(
                title: String(localized: "Full Screen"),
                image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")
            ) { [weak self] _ in
                self?.toggleFullscreen()
            })
        }
        if mode.showsVideo, isVideoFullscreen {
            items.append(UIMenu(
                title: String(localized: "Full Screen Chat"),
                image: UIImage(systemName: "bubble.left.and.text.bubble.right"),
                children: fullscreenChatMenuActions
            ))
        }
        if let whatWasSaidAction { items.append(whatWasSaidAction) }
        items.append(beamMenuAction)
        items.append(UIAction(
            title: String(localized: "Open in Chats"),
            image: UIImage(systemName: "bubble.left.and.bubble.right")
        ) { [weak self] _ in
            guard let self else { return }
            ChatsModel.shared.open(ChatsModel.Entry(id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName))
            Haptics.selection()
            (tabBarController as? RootTabBarController)?.select(.chats)
        })
        return UIMenu(children: items)
    }

    private func setAudioOnly(_ on: Bool) {
        guard on != mode.audioOnly else { return }
        videoController?.setAudioOnly(on)
    }

    func goBack() {
        guard let navigationController else { return }
        if navigationController.viewControllers.first === self, StreamWindow.contains(view) {
            StreamWindow.close(view)
            return
        }
        guard navigationController.viewControllers.first !== self else {
            navigationController.dismiss(animated: true)
            return
        }
        navigationController.popViewController(animated: true)
    }

    /// A hidden bar takes UIKit's swipe back with it, so the page lends the navigation controller a
    /// delegate that allows the gesture on any page with somewhere to go back to, and gives the
    /// system's own delegate back when the bar returns.
    func applySwipeBack(enabled: Bool) {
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

    @objc func showVideos() {
        openVideos(section: .videos)
    }

    #if DEBUG
    func openClipsForScreenshot() {
        openVideos(section: .clips)
    }
    #endif

    private func openVideos(section: ChannelVideosViewController.Section) {
        navigationController?.pushViewController(
            ChannelVideosViewController(
                broadcasterID: channel.id,
                channelName: channel.broadcasterName,
                section: section
            ),
            animated: true
        )
    }

    let containerStack = UIStackView()
    let mainColumn = UIStackView()
    let mainSpacer = UIView()
    let foldGap = UIView()
    var foldGapHeight: NSLayoutConstraint!
    var videoHeightConstraint: NSLayoutConstraint?
    let videoContainer = UIView()
    let chatContainer = UIView()
    let dividerHandle = ColumnDividerView()
    let infoView = StreamInfoView()
    let aboutView = ChannelAboutView()
    let playerChrome = PlayerChromeView()
    private var systemPopDelegate: UIGestureRecognizerDelegate?
    private var gameToOpen: GameCategory?

    /// How the page is arranged: video above chat, video beside a chat column (iPad, wide
    /// windows), or video filling the screen with chat floating over it.
    enum Arrangement: Equatable {
        case stacked
        case sideBySide
        case immersive
    }

    struct LayoutState: Equatable {
        var arrangement: Arrangement
        var showsInfo: Bool
        var hidesNavigationBar: Bool
        var hidesSystemChrome: Bool
        var showsOverlayBackButton: Bool
        var centersChatColumn: Bool
        var fold: FoldRegion?
        var showsPlayerChrome: Bool
    }

    static let sideBySideMinimumWidth: CGFloat = 600
    static let minimumFoldColumn: CGFloat = 240
    static let chatColumnWidthKey = "channel.chatColumnWidth"
    static let chatColumnMaximumWidth: CGFloat = 720
    static let sidewaysChatMaximumWidth: CGFloat = 560

    /// Chat alone is centred at a readable measure rather than stretched across the window. A
    /// sideways phone has 734 points of width and 291 of height, so it takes the tighter measure:
    /// 720-point lines at 15-point type are a document, not a chat.
    static func chatMeasure(for size: CGSize) -> CGFloat {
        OrientationCoordinator.isSideways(size) ? sidewaysChatMaximumWidth : chatColumnMaximumWidth
    }

    var appliedLayout: LayoutState?
    var isApplyingLayout = false
    private var layoutRecheckQueued = false
    var prefersFullscreen = false
    var edgeConstraints: [NSLayoutConstraint] = []
    var safeAreaEdgeConstraints: [NSLayoutConstraint] = []
    var centeredColumnConstraints: [NSLayoutConstraint] = []
    var centeredColumnWidth: NSLayoutConstraint!
    var chatWidthConstraint: NSLayoutConstraint?
    var chatColumnWidth: CGFloat = {
        let stored = UserDefaults.standard.double(forKey: chatColumnWidthKey)
        return stored > 0 ? CGFloat(stored) : 0
    }()
    var dividerStartWidth: CGFloat = 0
    lazy var dividerPan = UIPanGestureRecognizer(target: self, action: #selector(handleDividerPan(_:)))
    var isVideoFullscreen = false
    lazy var chatOverlayDoubleTap = Self.makeChatOverlayDoubleTap(self)

    static let chatBandHeightKey = "channel.chatBandHeight"
    var fullscreenChatStage: FullscreenChatStage?
    var fullscreenChatConstraints: [NSLayoutConstraint] = []
    var fullscreenChatControlConstraints: [NSLayoutConstraint] = []
    var chatTickerBottom: NSLayoutConstraint?
    let fullscreenStageView = FullscreenChatStageView()
    let fullscreenPageDivider = ColumnDividerView()
    var glassBackdrop: UIView?
    let fullscreenChatControl = FullscreenChatControl()
    let fullscreenNotice = FullscreenNoticeView()
    let fullscreenChromeFader = IdleChromeFader()
    let fullscreenMemory = ChannelFullscreenMemory.shared
    var hasAnnouncedFullscreenSetup = false
    lazy var fullscreenFocusTap = Self.makeFullscreenFocusTap(self)
    let chatTicker = ChatTickerView()
    let bandDivider = BandDividerView()
    var videoPinConstraints: [NSLayoutConstraint] = []
    var bandDragStart: CGFloat = 0
    var dividerArmed = false
    var chatBandHeight: CGFloat = {
        let stored = UserDefaults.standard.double(forKey: chatBandHeightKey)
        return stored > 0 ? CGFloat(stored) : 0
    }()

    lazy var events = ChannelEventController(channelLogin: channel.broadcasterLogin, store: store)
    var eventCard: ChannelEventCardView { events.card }
    var eventBackdrop: EventBackdropView { events.backdrop }
    var eventCardConstraints: [NSLayoutConstraint] = []
    weak var eventHost: UIView?
    var isChatComposing = false
    /// How much of the window the keyboard last covered, for the band to make room for it while the viewer writes.
    var keyboardCover: CGFloat = 0
    lazy var eventsPoller = ChannelEventsPoller(login: channel.broadcasterLogin)
    private lazy var liveStatsPoller = LiveStatsPoller(userID: channel.id)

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
    var broadcasterName: String { channel.broadcasterName }

    var player: VideoViewController? { videoController }

    /// Single-key shortcuts stand down while the viewer types a chat message.
    var isTypingInChat: Bool { chatController?.isComposing ?? false }

    /// Whether a text field on the page owns the keys: the composer, or the chat's own search field.
    var isEditingText: Bool { isTypingInChat || chatController?.isSearching == true }

    func toggleFavoriteFromCommand() {
        toggleFavorite()
    }

    private var watchCountWork: DispatchWorkItem?
    private var hasCountedWatch = false
    private var liveSince: Date?
    private var longestLiveStretch: TimeInterval = 0

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        OrientationCoordinator.isPhone ? [.portrait, .landscapeLeft, .landscapeRight] : .all
    }

    override var prefersStatusBarHidden: Bool { currentLayout.hidesSystemChrome }
    override var prefersHomeIndicatorAutoHidden: Bool { currentLayout.hidesSystemChrome }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    var currentLayout: LayoutState {
        appliedLayout ?? layoutState(for: view.bounds.size)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        settleBackButton()
        scheduleWatchCount()
        liveSince = Date()
        navigationController?.setNavigationBarHidden(currentLayout.hidesNavigationBar, animated: animated)
        applySwipeBack(enabled: currentLayout.hidesNavigationBar)
        applyScreenBar()
        (tabBarController as? RootTabBarController)?.beginPlayback(keepsRails: currentLayout.arrangement == .sideBySide)
        eventsPoller.start()
        liveStatsPoller.start()
        events.resume()
        LookTasteStore.shared.visitBegan(self)
        ChatBeamStore.shared.visitBegan(self)
    }

    /// Stage Manager and the app switcher label the window with the channel being watched.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        videoController?.endSessionOwnership()
        restoreNavigationChrome()
        MidgarSignals.noteScreen("channel", feature: true)
        view.window?.windowScene?.title = channel.broadcasterName
        NowPlaying.shared.show(channel)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard navigationController?.viewControllers.contains(where: { $0 === self }) != true else { return }
        hasLeft = true
        stopWatchingForAnswers()
        pastChat?.stop()
        if handOffPlayback() { return }
        chatController?.endSession()
        chatTakenBack?.model.stop()
        NowPlaying.shared.clear(channel.id)
    }

    /// A push from a page whose search field is active ends that search during the push, and UIKit then shows the bar
    /// again over this page's own: the page's choice is applied once more when it is on screen.
    private func restoreNavigationChrome() {
        guard let navigation = navigationController, navigation.topViewController === self else { return }
        let hides = currentLayout.hidesNavigationBar
        guard navigation.isNavigationBarHidden != hides else { return }
        MidgarLog.info("channel page restored its navigation bar choice (hidden \(hides))", category: .ui)
        navigation.setNavigationBarHidden(hides, animated: false)
    }

    /// Stops everything the page started when the stream window holding it closes: the stream, its pollers and the
    /// system's Now Playing.
    func windowClosed() {
        eventsPoller.stop()
        liveStatsPoller.stop()
        events.pause()
        NowPlaying.shared.clear(channel.id)
        videoController?.teardownPlayerIfNeeded()
        MidgarLog.info("stream window closed for \(channel.broadcasterLogin)", category: .ui)
    }

    /// A page leaving the stack hands its live player to the floating bar rather than stopping it,
    /// so browsing continues with the stream still playing. The bar reopens this page on the same
    /// player when the viewer taps it.
    private func handOffPlayback() -> Bool {
        guard let video = videoController, video.canHandOff, !StreamWindow.contains(navigationController?.view) else { return false }
        let session = PlaybackSession.Channel(
            id: channel.id,
            login: channel.broadcasterLogin,
            name: channel.broadcasterName,
            title: lastAppliedTitle ?? channel.title,
            avatar: avatarImage
        )
        let scene = navigationController?.view.window?.windowScene
        let chat = chatController.map { PlaybackSession.Chat(model: $0.viewModel, viewer: $0.currentUserLogin) } ?? chatTakenBack
        chatTakenBack = nil
        video.willMove(toParent: nil)
        video.view.removeFromSuperview()
        video.removeFromParent()
        videoController = nil
        guard PlaybackSession.shared.adopt(video, channel: session, chat: chat, in: scene) else {
            chat?.model.stop()
            video.endSessionOwnership()
            video.teardownPlayerIfNeeded()
            return false
        }
        return true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        view.window?.windowScene?.title = nil
        cancelWatchCount()
        endLiveStretch()
        applySwipeBack(enabled: false)
        if opensFromPicture {
            navigationController?.setNavigationBarHidden(false, animated: false)
        } else {
            revealNavigationBarOnLeaving(animated: animated)
        }
        if navigationController?.topViewController !== self {
            navigationController?.setToolbarHidden(true, animated: false)
        }
        if isMovingFromParent {
            (tabBarController as? RootTabBarController)?.endPlayback()
            reportVisitEnded()
            LookTasteStore.shared.visitEnded(self)
            ChatBeamStore.shared.visitEnded(self)
        }
        if isMovingFromParent, let video = videoController, video.canHandOff {
            video.beginSessionOwnership()
        }
        eventsPoller.stop()
        liveStatsPoller.stop()
        events.pause()
    }

    /// Counts the stream as watched for ``WatchOffer`` once this visit has stayed on a confirmed live stream
    /// continuously for `ReviewPrompt.watchedAfter`, once per visit however often the viewer steps away to the
    /// channel's videos and back; leaving before then, or never getting a positive live confirmation (an offline
    /// channel, or a run of failed polls), counts nothing.
    private func scheduleWatchCount() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hasConfirmedLiveStream, !self.isStreamOffline, !self.hasCountedWatch else { return }
            self.hasCountedWatch = true
            WatchOffer.shared.noteStreamWatched(isMember: SupporterStore.shared.isSupporter)
            if let game = self.gameToOpen {
                SearchTasteStore.shared.noteWatched(gameID: game.id, name: game.name)
            }
        }
        watchCountWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + ReviewPrompt.watchedAfter, execute: work)
    }

    private func cancelWatchCount() {
        watchCountWork?.cancel()
        watchCountWork = nil
    }

    /// Ends the stretch timed since the page came on screen and keeps the visit's longest stretch on a stream
    /// confirmed live. A stream going offline ends the stretch there, and a channel that never answered live, or
    /// one already offline, adds nothing.
    private func endLiveStretch() {
        guard let start = liveSince else { return }
        liveSince = nil
        guard hasConfirmedLiveStream, !isStreamOffline else { return }
        longestLiveStretch = max(longestLiveStretch, Date().timeIntervalSince(start))
    }

    /// The end of the visit. Founding Member's offer speaks for it when this watch earned one; otherwise the watch
    /// is reported to ``ReviewPrompt`` over the page the viewer comes back to, once the way back has finished. A back
    /// swipe let go of half-way reports nothing, and neither does leaving for another stream.
    private func reportVisitEnded() {
        guard !WatchOffer.shared.offerIfDue(afterLeaving: self),
              let moment = ReviewPrompt.watchMoment(liveFor: longestLiveStretch),
              let underneath = navigationController?.topViewController,
              !(underneath is PlaybackPage)
        else { return }
        guard let transition = transitionCoordinator else {
            ReviewPrompt.note(moment, from: underneath)
            return
        }
        transition.animate(alongsideTransition: nil) { context in
            guard !context.isCancelled else { return }
            ReviewPrompt.note(moment, from: underneath)
        }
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
        observeClipSuppression()
        observeLookTaste()
        observeBeam()
        prefersFullscreen = store.current.opensStreamsFullscreenEnabled
        setUpLayout()
        observeOverlayChatSettings()
        observeKeyboardForChatBand()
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

    /// Follows the Overlay card's hidden switch, opacity, side, width and message box from Settings into the stage.
    private func observeOverlayChatSettings() {
        store.changes
            .map { settings in
                [String(settings.overlayChatBackdrop.rawValue), String(settings.overlayChatComposerShown), String(settings.overlayChatHiddenEnabled), settings.overlayChatEdge.rawValue, settings.overlayChatSize.rawValue, String(settings.overlayChatWidthPoints ?? 0), String(settings.remembersFullscreenPerChannelEnabled)]
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.fullscreenChatStage != nil else { return }
                let hidden = self.fullscreenSettings.overlayChatHiddenEnabled
                if self.chosenFullscreenChatLayout == .glass, self.fullscreenChatHidden != hidden {
                    self.fullscreenChatHidden = hidden
                    if self.fullscreenChatHidden { self.chatController?.endComposing() }
                }
                self.applyFullscreenChat(self.currentLayout)
            }
            .store(in: &cancellables)
    }

    /// The stream's picture from the list that opened this page, shown in the player until the stream's first frame.
    var openingPicture: UIImage?

    /// Whether the page grows out of that picture and shrinks back into it. The list's navigation bar is then back before
    /// the page moves: sliding in during the zoom, it drew the list's large title over the first rows.
    var opensFromPicture = false

    private var avatarURL: URL?
    /// The picture a share of this page leads with: the stream while it is live, else the channel's face.
    private(set) var shareArtwork: URL?
    private var avatarImage: UIImage?

    private func loadStreamInfo() {
        infoView.configure(channel: channel)
        miniPlayer.configure(name: channel.broadcasterName, title: channel.title)
        videoController?.setNowPlayingMetadata(title: channel.title, channelName: channel.broadcasterName)
        gameToOpen = channel.gameName.isEmpty ? nil : GameCategory(id: channel.gameID, name: channel.gameName, boxArtURLTemplate: "")
        infoView.onTapViewers = { [weak self] in self?.chatController?.presentChatters() }
        infoView.onShare = { [weak self] button in self?.share(from: button) }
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
                self.avatarImage = image
                self.miniPlayer.setAvatar(image)
                self.aboutView.setAvatar(image)
                PlaybackSession.shared.update(avatar: image)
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
    private var tasteNotedGameID: String?
    private(set) var lastAppliedTitle: String?

    private func applyLiveStream(_ stream: LiveStream) {
        isStreamOffline = false
        if !hasConfirmedLiveStream { loadPoster(of: stream) }
        hasConfirmedLiveStream = true
        infoView.configure(stream: stream)
        noteSpokenLanguage(stream.language)
        shareArtwork = stream.thumbnailURL(width: 640, height: 360)
        if !stream.gameName.isEmpty {
            gameToOpen = GameCategory(id: stream.gameID, name: stream.gameName, boxArtURLTemplate: "")
        }
        noteTaste(stream)
        guard lastAppliedTitle != stream.title else { return }
        lastAppliedTitle = stream.title
        applyMetadata(title: stream.title)
    }

    /// Teaches Search the category of the stream on screen, once per category a visit shows.
    private func noteTaste(_ stream: LiveStream) {
        guard !stream.gameID.isEmpty, tasteNotedGameID != stream.gameID else { return }
        tasteNotedGameID = stream.gameID
        SearchTasteStore.shared.noteVisit(gameID: stream.gameID, name: stream.gameName)
    }

    private func applyOffline() {
        guard !isStreamOffline else { return }
        endLiveStretch()
        isStreamOffline = true
        gameToOpen = nil
        lastAppliedTitle = nil
        infoView.setOffline()
        shareArtwork = avatarURL
        applyMetadata(title: channel.title)
    }

    private func applyMetadata(title: String) {
        miniPlayer.configure(name: channel.broadcasterName, title: title)
        PlaybackSession.shared.update(title: title, avatar: avatarImage)
        videoController?.setNowPlayingMetadata(
            title: title,
            channelName: channel.broadcasterName,
            avatarURL: avatarURL
        )
    }

    @objc private func toggleChatOnly() {
        setChatOnly(!mode.chatOnly)
    }

    func updateChatOnlyButton() {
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
        applyLayoutAnimated()
    }

    /// A TV taking the picture gets the video, even from audio only, and keeps it through chat only; losing it while the
    /// page shows only chat stops the stream, as chat only does on this device.
    private func applyExternalRoute(_ route: ExternalRoute?) {
        guard route != mode.externalRoute else { return }
        mode.externalRoute = route
        if route != nil, mode.audioOnly { videoController?.setAudioOnly(false) }
        if mode.chatOnly { videoController?.setStreamActive(mode.streamPlays) }
        applyLayoutAnimated()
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
        }, completion: { [weak self] _ in
            guard let self, self.appliedLayout != nil, self.layoutState(for: self.view.bounds.size) != self.appliedLayout else { return }
            self.applyLayout(for: self.view.bounds.size)
        })
    }

    /// Window resizes on iPad do not all arrive as transitions, so the arrangement is also
    /// rechecked whenever the page lays out at a size that calls for a different one.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateAboutVisibility()
        updateEventOverlayOrder()
        queueLayoutRecheckIfNeeded()
    }

    /// Rebuilding the page tears down and installs the stream, the chat and the full-screen stage, so it never runs
    /// inside a layout pass: iOS ended Embr 1.8.0 for blocking a scene update while a rebuild started here was laying
    /// the chat out again within the pass (crash card 0fc108969e8182f3). A transition rebuilds alongside its own
    /// animation and settles once it ends, so the recheck leaves it alone and otherwise runs once, after the pass.
    private func queueLayoutRecheckIfNeeded() {
        guard !isApplyingLayout, !layoutRecheckQueued, transitionCoordinator == nil, appliedLayout != nil,
              layoutState(for: view.bounds.size) != appliedLayout else { return }
        layoutRecheckQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutRecheckQueued = false
            guard self.transitionCoordinator == nil, self.appliedLayout != nil,
                  self.layoutState(for: self.view.bounds.size) != self.appliedLayout else { return }
            self.applyLayout(for: self.view.bounds.size)
        }
    }


    var videoAspectConstraints: [NSLayoutConstraint] = []

    var fullscreenChatHidden = false
    var answerWatch: AnswerWatch?
    var pastAnswerWatch: PastAnswerWatch?
    var answerOffer: AnswerOffer?
    var pastChat: PastChatController?

    private func loadChildren() {
        let taken = PlaybackSession.shared.take(for: channel.id)
        let adopted = taken?.player
        chatTakenBack = taken?.chat
        if adopted == nil, PlaybackSession.shared.isRunning {
            PlaybackSession.shared.stop()
        }
        let video = adopted ?? VideoViewController(
            source: .live(login: channel.broadcasterLogin),
            active: mode.streamPlays
        )
        video.setMiniPlayerMode(false)
        video.onDoubleTapToggleChat = { [weak self] in
            guard let self else { return }
            self.performPictureGesture(self.fullscreenGestures.pictureDoubleTap)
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
            if !visible { self?.fullscreenChromeFader.wake() }
            self?.updateFullscreenChatChromeVisibility(controlsVisible: visible)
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
        videoPinConstraints = [
            video.view.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            video.view.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            video.view.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            video.view.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor)
        ]
        NSLayoutConstraint.activate(videoPinConstraints)
        video.didMove(toParent: self)
        videoController = video
        if adopted == nil, let openingPicture { video.setPoster(openingPicture) }
        video.setSuppressedMute(clipsSuppressed)
        takeOver(video)
        video.setBackButtonHidden(!currentLayout.showsOverlayBackButton)
        video.setTopInset(currentLayout.showsPlayerChrome ? PlayerChromeView.bandHeight : 0)
        wireSubtitles(of: video)
        wireRewind(of: video)

        Task { [weak self] in
            guard let self else { return }
            let user = await self.auth.currentUser()
            await self.holdForOpening()
            guard !self.hasLeft else { return }
            #if DEBUG
            self.attachChat(user: user ?? Self.posedChatUser)
            #else
            self.attachChat(user: user)
            #endif
        }
    }

    private func attachChat(user: AuthenticatedUser?) {
        let loggedIn = user != nil
        let kept = keptChat(for: user)
        let viewModel = kept ?? .live(in: channel, viewer: user?.login)
        let chat = ChatViewController(viewModel: viewModel, isAnonymous: !loggedIn, currentUserLogin: user?.login, broadcasterLogin: channel.broadcasterLogin)
        chat.delegate = self
        chat.setComposerDock(.foot)
        chat.pageToShare = { [weak self, channel] in
            self?.pageToShare(with: $0) ?? .channel(id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName)
        }
        chat.setBeam(ChatBeamStore.shared.beam(for: self))
        chat.onNewestMessage = { [weak self] message in
            self?.chatTicker.show(ChatTickerContent(message: message), animated: true)
        }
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
        if kept != nil { viewModel.replay() }
        watchForAnswers(in: chat, viewer: user?.login)
        followPicture(with: chat)
        infoView.follow(viewModel.presence)
        chatLoggedIn = loggedIn
        applyImmersive(currentLayout.arrangement == .immersive)
        applyFullscreenChat(currentLayout)
    }

    /// The chat that floated with the stream, when it is still the viewer's own; one of somebody who has signed out or in
    /// meanwhile ends here.
    private func keptChat(for user: AuthenticatedUser?) -> ChatViewModel? {
        guard let chat = chatTakenBack else { return nil }
        chatTakenBack = nil
        guard chat.viewer == user?.login else {
            chat.model.stop()
            return nil
        }
        return chat.model
    }

    private func reattachChat(user: AuthenticatedUser?) {
        removeFullscreenChatStage()
        isVideoFullscreen = false
        if let existing = chatController {
            stopWatchingForAnswers()
            existing.endSession()
            existing.willMove(toParent: nil)
            existing.view.removeFromSuperview()
            existing.removeFromParent()
            chatController = nil
        }
        attachChat(user: user)
    }
}
