import UIKit
import Combine
import EmbrCore
import MidgarCore

@MainActor
final class VODViewController: UIViewController {
    let vod: VideoOnDemand
    let video: VideoViewController
    let videoContainer = UIView()
    let chatContainer = UIView()
    let playerChrome = PlayerChromeView()
    /// Where the title and the way back stand in full screen: beside the chat card, like the player's controls.
    let chromeRoom = PlayerRoom()
    let overlayStageView = FullscreenChatStageView()
    let overlayControl = OverlayChatControl()
    let overlayChromeFader = IdleChromeFader()

    var chat: ChatViewController?
    private var chatViewModel: ChatViewModel?
    var layoutConstraints: [NSLayoutConstraint] = []
    var paneConstraints: [NSLayoutConstraint] = []
    var overlayConstraints: [NSLayoutConstraint] = []
    var glassBackdrop: UIView?
    private var isSideBySide = false
    private var fold: FoldRegion?
    private var isTabletFullscreen = false
    private var hasAppliedLayout = false
    var cancellables = Set<AnyCancellable>()
    var answerWatch: PastAnswerWatch?

    var isFullscreenApplied = false
    var overlayChatHidden = false

    private static let sideBySideMinimumWidth: CGFloat = 820

    /// - Parameter moment: where a shared link starts the video, in place of where the viewer left it.
    init(vod: VideoOnDemand, startingAt moment: TimeInterval? = nil) {
        self.vod = vod
        self.video = VideoViewController(source: .vod(id: vod.id))
        super.init(nibName: nil, bundle: nil)
        title = vod.title
        hidesBottomBarWhenPushed = true
        navigationItem.largeTitleDisplayMode = .never
        if let moment { video.resumeTarget = moment } else { resumeFromLibrary() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var channel: ChannelInfo {
        ChannelInfo(
            id: vod.userID,
            broadcasterLogin: vod.userLogin,
            broadcasterName: vod.userName,
            gameID: "",
            gameName: "",
            title: vod.title,
            language: "",
            tags: [],
            isLive: false
        )
    }

    override var prefersStatusBarHidden: Bool { isFullscreenApplied }
    override var prefersHomeIndicatorAutoHidden: Bool { isFullscreenApplied }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setUpVideo()
        setUpWatchLaterButton()
        setUpChatContainer()
        setUpPlayerChrome()
        setUpOverlayControl()
        attachChat()
        observeOverlaySettings()
        updateLayout(force: true)
        Fold.relayout(view)
        #if DEBUG
        poseVODForScreenshot()
        #endif
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: VODViewController, _) in
            controller.updateLayout(force: true)
        }
    }

    /// Everything opened over a full-screen picture keeps clear of the hidden status bar, whoever made it.
    override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        SheetShape.keepUnderHiddenBar(controller, over: self)
        super.present(controller, animated: animated, completion: completion)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayout(force: false)
        if isFullscreenApplied { updateOverlayStageGeometry() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        noteProgress(video.lastProgress, flush: true)
        if isMovingFromParent {
            revealNavigationBarOnLeaving(animated: animated)
            if isFullscreenApplied { (tabBarController as? RootTabBarController)?.endPlayback() }
            setNeedsStatusBarAppearanceUpdate()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }

    private func setUpVideo() {
        videoContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(videoContainer)
        addChild(video)
        video.view.translatesAutoresizingMaskIntoConstraints = false
        videoContainer.addSubview(video.view)
        NSLayoutConstraint.activate([
            video.view.topAnchor.constraint(equalTo: videoContainer.topAnchor),
            video.view.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
            video.view.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),
            video.view.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor)
        ])
        video.didMove(toParent: self)
        video.setBackButtonHidden(true)
        video.onProgress = { [weak self] progress in
            self?.chatViewModel?.setPlayback(seconds: progress.current)
            self?.noteProgress(progress)
        }
        video.onToggleFullscreen = { [weak self] in
            self?.toggleVideoFullscreen()
        }
        video.onControlsVisibilityChanged = { [weak self] visible in
            if !visible { self?.overlayChromeFader.wake() }
            self?.updateOverlayChromeVisibility(controlsVisible: visible)
        }
        wireSubtitles()
    }

    private func setUpChatContainer() {
        chatContainer.translatesAutoresizingMaskIntoConstraints = false
        chatContainer.backgroundColor = Theme.background
        view.addSubview(chatContainer)
    }

    private func setUpPlayerChrome() {
        playerChrome.titleText = vod.title
        playerChrome.setShowsActions(false)
        playerChrome.onBack = { [weak self] in self?.goBack() }
        playerChrome.isHidden = true
        view.addSubview(playerChrome)
        chromeRoom.install(in: view)
        NSLayoutConstraint.activate([
            playerChrome.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            playerChrome.leadingAnchor.constraint(equalTo: chromeRoom.leadingAnchor),
            playerChrome.trailingAnchor.constraint(equalTo: chromeRoom.trailingAnchor)
        ])
    }

    private func setUpOverlayControl() {
        overlayControl.menuElements = { [weak self] in
            guard let self else { return [] }
            return OverlayChatMenu.elements(
                settings: SettingsStore.shared.current,
                hidden: self.overlayChatHidden,
                canCompose: false,
                onToggleHidden: { [weak self] in self?.toggleOverlayChatHidden() },
                onSendMessage: nil,
                onChange: { [weak self] change in self?.applyOverlayChange(change) }
            )
        }
        overlayControl.onMenuPresented = { [weak self] open in self?.overlayChromeFader.hold(open) }
        wireOverlayGestures()
        overlayChromeFader.attach(to: view)
        overlayChromeFader.onChange = { [weak self] _ in
            guard let self else { return }
            self.updateOverlayChromeVisibility(controlsVisible: self.video.overlay.controlsVisible)
        }
        overlayControl.setPresented(false, animated: false)
        view.addSubview(overlayControl)
        NSLayoutConstraint.activate([
            overlayControl.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            overlayControl.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -10)
        ])
    }

    private func attachChat() {
        Task { [weak self] in
            guard let self else { return }
            let user = await AppContainer.shared.auth.currentUser()
            let loggedIn = user != nil
            let room = AppContainer.shared.makeChatRoom(
                channel: self.channel,
                loggedIn: loggedIn,
                mode: .vod(videoID: self.vod.id)
            )
            let viewModel = ChatViewModel(room: room, currentUserLogin: user?.login)
            let controller = ChatViewController(
                viewModel: viewModel,
                isAnonymous: !loggedIn,
                currentUserLogin: user?.login,
                broadcasterLogin: self.channel.broadcasterLogin,
                readOnly: true
            )
            controller.pageToShare = { [weak self, vod = self.vod] in .video(vod, with: $0) ?? self?.pageAtThisMoment ?? .video(vod) }
            self.chatViewModel = viewModel
            self.chat = controller
            self.addChild(controller)
            controller.view.translatesAutoresizingMaskIntoConstraints = false
            self.chatContainer.addSubview(controller.view)
            NSLayoutConstraint.activate([
                controller.view.topAnchor.constraint(equalTo: self.chatContainer.topAnchor),
                controller.view.leadingAnchor.constraint(equalTo: self.chatContainer.leadingAnchor),
                controller.view.trailingAnchor.constraint(equalTo: self.chatContainer.trailingAnchor),
                controller.view.bottomAnchor.constraint(equalTo: self.chatContainer.bottomAnchor)
            ])
            controller.didMove(toParent: self)
            self.watchForAnswers(in: controller)
            self.video.setFloatingChat(controller)
            if self.isFullscreenApplied {
                controller.view.backgroundColor = .clear
                self.applyOverlayStageConfiguration(reapplyBackdrop: true)
            }
        }
    }

    private func observeOverlaySettings() {
        SettingsStore.shared.changes
            .map { settings in
                [
                    String(settings.overlayChatBackdrop.rawValue),
                    settings.overlayChatEdge.rawValue,
                    settings.overlayChatSize.rawValue,
                    String(settings.overlayChatWidthPoints ?? 0),
                    String(settings.overlayChatHiddenEnabled)
                ]
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.isFullscreenApplied else { return }
                let settings = SettingsStore.shared.current
                self.overlayChatHidden = settings.overlayChatHiddenEnabled
                self.applyOverlayStageConfiguration(reapplyBackdrop: true)
            }
            .store(in: &cancellables)
    }

    private func updateLayout(force: Bool) {
        let size = view.bounds.size
        guard size.width > 0 else { return }
        let fullscreen = shouldBeFullscreen(size)
        let sideBySide = !fullscreen && size.width >= Self.sideBySideMinimumWidth
        let fold = Fold.region(in: view)
        guard force || !hasAppliedLayout || fullscreen != isFullscreenApplied || sideBySide != isSideBySide || fold != self.fold else { return }
        hasAppliedLayout = true
        self.fold = fold
        let wasFullscreen = isFullscreenApplied
        isFullscreenApplied = fullscreen
        isSideBySide = sideBySide
        if fullscreen {
            if !wasFullscreen { enterFullscreen() } else { updateOverlayStageGeometry() }
        } else {
            if wasFullscreen { leaveFullscreen() }
            applyRegularLayout(sideBySide: sideBySide)
        }
    }

    private func shouldBeFullscreen(_ size: CGSize) -> Bool {
        if OrientationCoordinator.usesTabletLayout(for: size) { return isTabletFullscreen }
        return size.width > size.height
    }

    /// The picture and its chat: beside each other in a wide window, one under the other in a narrow one, and on the two
    /// halves of a device that is partly folded, with nothing over the crease.
    private func applyRegularLayout(sideBySide: Bool) {
        NSLayoutConstraint.deactivate(layoutConstraints)
        var constraints: [NSLayoutConstraint] = []
        chatContainer.isHidden = false
        if sideBySide {
            let pages: [NSLayoutConstraint] = if case .vertical(let minX, let maxX)? = fold {
                [
                    videoContainer.trailingAnchor.constraint(equalTo: view.leadingAnchor, constant: minX),
                    chatContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: maxX)
                ]
            } else {
                [
                    videoContainer.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.62),
                    chatContainer.leadingAnchor.constraint(equalTo: videoContainer.trailingAnchor)
                ]
            }
            constraints += pages + [
                videoContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                videoContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                videoContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                chatContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                chatContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                chatContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ]
        } else {
            let half: [NSLayoutConstraint] = if case .horizontal(let minY, let maxY)? = fold {
                [
                    videoContainer.bottomAnchor.constraint(lessThanOrEqualTo: view.topAnchor, constant: minY),
                    chatContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: maxY)
                ]
            } else {
                [chatContainer.topAnchor.constraint(equalTo: videoContainer.bottomAnchor)]
            }
            let videoHeight = videoContainer.heightAnchor.constraint(equalTo: view.widthAnchor, multiplier: 9.0 / 16.0)
            videoHeight.priority = .defaultHigh
            constraints += half + [
                videoContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                videoContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                videoContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                videoHeight,
                videoContainer.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.55),
                videoContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
                chatContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                chatContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                chatContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ]
        }
        layoutConstraints = constraints
        NSLayoutConstraint.activate(constraints)
    }

    private func toggleVideoFullscreen() {
        if OrientationCoordinator.usesTabletLayout(for: view.bounds.size) {
            isTabletFullscreen.toggle()
            updateLayout(force: true)
            return
        }
        guard let scene = view.window?.windowScene else { return }
        OrientationCoordinator.phoneMask = [.portrait, .landscapeLeft, .landscapeRight]
        view.window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        let target: UIInterfaceOrientationMask = view.bounds.width > view.bounds.height ? .portrait : .landscapeRight
        OrientationCoordinator.rotate(scene, to: target) { error in
            MidgarLog.notice("fullscreen rotate failed: \(error.localizedDescription)", category: .ui)
        }
    }

    private func goBack() {
        guard let navigationController else {
            dismiss(animated: true)
            return
        }
        if navigationController.viewControllers.first === self {
            dismiss(animated: true)
        } else {
            navigationController.popViewController(animated: true)
        }
    }
}

extension VODViewController: EscapeDismissing {
    var canDismissWithEscape: Bool { isFullscreenApplied }

    func dismissWithEscape() {
        toggleVideoFullscreen()
    }
}
