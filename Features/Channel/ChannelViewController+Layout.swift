import UIKit
import EmbrCore
import MidgarCore

extension ChannelViewController {

    static func makeChatOverlayDoubleTap(_ target: ChannelViewController) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer(target: target, action: #selector(ChannelViewController.handleOverlayDoubleTap))
        recognizer.numberOfTapsRequired = 2
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = target
        return recognizer
    }

    static func makeFullscreenFocusTap(_ target: ChannelViewController) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer(target: target, action: #selector(ChannelViewController.expandFocusedPicture))
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = target
        return recognizer
    }

    /// The About card appears only when the side-by-side layout leaves room for all of it under
    /// the stream details; it never takes height from the video. The columns are laid out after the
    /// page itself, so after a turn they still have their old size here until they are asked.
    func updateAboutVisibility() {
        containerStack.layoutIfNeeded()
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
        Self.setArranged(aboutView, hidden: !fits)
    }

    /// A phone-sized window keeps the phone rule: portrait stacks video over chat, landscape goes
    /// fullscreen. Windows with room for it (every iPad window, the inner display of a foldable
    /// phone) get video beside a chat column once they are wide enough, and go fullscreen only when
    /// asked. A partly folded device adds the fold to the state, so the columns divide on it.
    func layoutState(for size: CGSize) -> LayoutState {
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
            centersChatColumn: !mode.showsVideo && size.width > Self.chatMeasure(for: size) + 40 && foldInUse == nil,
            fold: foldInUse,
            showsPlayerChrome: arrangement == .stacked && mode.showsVideo
        )
    }

    /// With the video stacked above the chat, writing a message folds the stream details away so the chat keeps a
    /// few lines in view above the keyboard.
    func composingCollapsesInfo(_ state: LayoutState) -> Bool {
        isChatComposing && state.arrangement == .stacked
    }

    /// Changes a stack's arranged view only when its state really changes: a stack view counts a hide repeated inside
    /// an animation, as a rotation or a full-screen layout switch makes it, and then keeps the view collapsed after it
    /// is shown again, which left the chat a sliver under a stretched info card after full screen.
    static func setArranged(_ view: UIView, hidden: Bool) {
        guard view.isHidden != hidden else { return }
        view.isHidden = hidden
    }

    static func isVertical(_ fold: FoldRegion) -> Bool {
        if case .vertical = fold { return true }
        return false
    }

    func setUpLayout() {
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

        dividerHandle.addGestureRecognizer(dividerPan)
        dividerHandle.onAccessibilityAdjust = { [weak self] delta in
            self?.adjustChatColumn(by: delta)
        }

        fullscreenStageView.addGestureRecognizer(chatOverlayDoubleTap)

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
        fullWidth.priority = .required - 1
        centeredColumnWidth = containerStack.widthAnchor.constraint(lessThanOrEqualToConstant: Self.chatColumnMaximumWidth)
        centeredColumnConstraints = [
            containerStack.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
            centeredColumnWidth,
            containerStack.widthAnchor.constraint(lessThanOrEqualTo: safeArea.widthAnchor),
            fullWidth
        ]
        NSLayoutConstraint.activate([
            containerStack.topAnchor.constraint(equalTo: safeArea.topAnchor),
            containerStack.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        setUpReflection()
        Fold.relayout(view)
        setUpFullscreenChatControl()
        applyLayout()
    }

    private func setUpFullscreenChatControl() {
        view.addSubview(fullscreenChatControl)
        fullscreenChatControl.isHidden = true
        fullscreenChatControl.onStep = { [weak self] in self?.stepFullscreenChatLayout() }
        fullscreenChatControl.onSelect = { [weak self] layout in self?.setFullscreenChatLayout(layout) }
        fullscreenChatControl.extraMenuElements = { [weak self] in self?.fullscreenChatExtraMenuElements ?? [] }
        fullscreenChatControl.onMenuPresented = { [weak self] open in self?.fullscreenChromeFader.hold(open) }
        fullscreenChromeFader.attach(to: view)
        fullscreenChromeFader.onChange = { [weak self] _ in self?.updateFullscreenChatChromeVisibility() }
        fullscreenStageView.onOverlayResizeActivity = { [weak self] in self?.fullscreenChromeFader.wake() }
        fullscreenStageView.onPictureCovered = { [weak self] in self?.videoController?.overlay.room.setCover($0) }
        chatTicker.isHidden = true
        chatTicker.onExpand = { [weak self] in self?.setFullscreenChatLayout(.glass) }
        let dividerPan = UIPanGestureRecognizer(target: self, action: #selector(handleFullscreenDividerPan(_:)))
        bandDivider.addGestureRecognizer(dividerPan)
        bandDivider.onAccessibilityAdjust = { [weak self] delta in
            self?.adjustChatBand(by: delta)
        }
        fullscreenPageDivider.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(handleFullscreenDividerPan(_:))))
        fullscreenPageDivider.onAccessibilityAdjust = { [weak self] delta in
            self?.adjustFullscreenChatWidth(by: delta)
        }
        wireFullscreenGestures()
        fullscreenChatControlConstraints = [
            fullscreenChatControl.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            fullscreenChatControl.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -10)
        ]
        NSLayoutConstraint.activate(fullscreenChatControlConstraints)
        setUpFullscreenNotice()
    }

    private func setUpFullscreenNotice() {
        view.addSubview(fullscreenNotice)
        NSLayoutConstraint.activate([
            fullscreenNotice.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            fullscreenNotice.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            fullscreenNotice.widthAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor, constant: -120),
            fullscreenNotice.widthAnchor.constraint(lessThanOrEqualToConstant: 460)
        ])
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        refreshFoldInsets()
    }

    /// The fold's columns are measured before the bar's inset arrives on the display move, so the
    /// chat column and the crease are measured again against the safe area the window really has.
    func refreshFoldInsets() {
        guard case .vertical(let minX, let maxX)? = currentLayout.fold else { return }
        let insets = view.safeAreaInsets
        guard view.bounds.width > 0 else { return }
        let chatWidth = view.bounds.width - insets.right - maxX
        guard chatWidth >= Self.minimumFoldColumn, minX - insets.left >= Self.minimumFoldColumn else { return }
        containerStack.spacing = maxX - minX
        chatWidthConstraint?.constant = chatWidth
        view.setNeedsLayout()
    }

    /// The navigation bar and the back swipe belong to whichever page is on top of the stack. A channel page under its
    /// Clips list still relays out when the window turns behind a clip, and hiding the bar from there left the list with
    /// no bar and no way back; `viewWillAppear` applies this page's own choice when it is on top again. It does so for a page
    /// that is only being built as well: hiding the bar then moved the list the page opens over before that knew it was
    /// left, and it came back a title's height up, under the clock.
    private func applyNavigationChrome(hidesNavigationBar: Bool) {
        guard view.window != nil, navigationController?.topViewController === self else { return }
        navigationController?.setNavigationBarHidden(hidesNavigationBar, animated: true)
        applySwipeBack(enabled: hidesNavigationBar)
    }

    func applyLayout(for size: CGSize? = nil) {
        let size = size ?? view.bounds.size
        let state = layoutState(for: size)
        isApplyingLayout = true
        defer { isApplyingLayout = false }
        appliedLayout = state

        applyNavigationChrome(hidesNavigationBar: state.hidesNavigationBar)
        screenBar.setSuppressed(state.arrangement == .immersive)
        videoController?.setBackButtonHidden(!state.showsOverlayBackButton)
        playerChrome.isHidden = !state.showsPlayerChrome
        playerChrome.externalText = mode.externalRoute?.playingOnText
        videoController?.overlay.pageNamesExternal = state.showsPlayerChrome
        playerChrome.setVisible(videoController?.overlay.controlsVisible ?? true, animated: false)
        videoController?.setTopInset(state.showsPlayerChrome ? PlayerChromeView.bandHeight : 0)
        miniPlayer.setExternalRoute(mode.externalRoute)
        miniPlayer.place(atTopOf: state.arrangement == .sideBySide ? mainColumn : containerStack, shown: mode.showsMiniPlayer)
        Self.setArranged(videoContainer, hidden: !mode.showsVideo)
        infoView.isCompact = state.arrangement != .sideBySide
        Self.setArranged(infoView, hidden: !state.showsInfo || composingCollapsesInfo(state))
        infoView.alpha = infoView.isHidden ? 0 : 1
        if state.arrangement != .sideBySide { Self.setArranged(aboutView, hidden: true) }
        Self.setArranged(mainSpacer, hidden: state.arrangement != .sideBySide)
        Self.setArranged(mainColumn, hidden: !mode.showsVideo && state.arrangement != .sideBySide)
        containerStack.axis = state.arrangement == .stacked ? .vertical : .horizontal

        applyContainerEdges(state)
        applyVideoSizing(state)
        applyChatColumn(state, width: size.width)
        applyFold(state)
        applyImmersive(state.arrangement == .immersive)
        applyFullscreenChat(state)
        let tabBar = tabBarController as? RootTabBarController
        if state.arrangement == .sideBySide {
            tabBar?.endPlayback()
        } else {
            tabBar?.beginPlayback()
        }
        applyReflection()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        view.layoutIfNeeded()
    }

    /// Chat only, audio only and a TV taking the picture rearrange the page instead of jumping it,
    /// matching the 0.3 s the fullscreen switch already uses.
    func applyLayoutAnimated() {
        let changes = { self.applyLayout() }
        guard !Motion.reduced else {
            changes()
            return
        }
        UIView.animate(
            withDuration: 0.3,
            delay: 0,
            options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState],
            animations: changes
        )
    }

    /// Content keeps clear of the sidebar, window controls and a foldable phone's side bar through
    /// the safe area; fullscreen video runs edge to edge; chat alone on a wide window is centered
    /// at a readable width.
    func applyContainerEdges(_ state: LayoutState) {
        NSLayoutConstraint.deactivate(edgeConstraints + safeAreaEdgeConstraints + centeredColumnConstraints)
        if state.centersChatColumn {
            centeredColumnWidth.constant = Self.chatMeasure(for: view.bounds.size)
            NSLayoutConstraint.activate(centeredColumnConstraints)
        } else if state.arrangement != .immersive || chosenFullscreenChatLayout.dividesTheWindow {
            NSLayoutConstraint.activate(safeAreaEdgeConstraints)
        } else {
            NSLayoutConstraint.activate(edgeConstraints)
        }
    }

    /// Stacked, the video is exactly 16:9 across the width. Beside the chat column it may give
    /// up height so the stream details below it stay on screen; the player letterboxes.
    func applyVideoSizing(_ state: LayoutState) {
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
    func applyFold(_ state: LayoutState) {
        foldGapHeight.constant = 0
        Self.setArranged(foldGap, hidden: true)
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
            Self.setArranged(foldGap, hidden: false)
        }
    }

    func applyChatColumn(_ state: LayoutState, width: CGFloat) {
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

    /// The chat keeps its share of the page when the sidebar comes or goes beside it and when its window grows or shrinks
    /// without a transition, in full screen too, which is laid out before the sidebar has made room for it. A column that
    /// ends at the fold or is under a finger is left alone.
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if fullscreenChatStage != nil {
            guard fullscreenPageDivider.gestureRecognizers?.contains(where: { $0.state == .began || $0.state == .changed }) != true else { return }
            let width = FullscreenChatLayout.columnWidth(chatColumnWidth, windowWidth: view.bounds.width)
            if fullscreenStageView.chatWidth != width { fullscreenStageView.chatWidth = width }
            return
        }
        guard let state = appliedLayout, state.arrangement == .sideBySide, state.fold == nil, let constraint = chatWidthConstraint,
              dividerPan.state != .began, dividerPan.state != .changed else { return }
        let width = clampedChatWidth(chatColumnWidth, windowWidth: view.bounds.width)
        if constraint.constant != width { constraint.constant = width }
    }

    /// The chat column starts near a third of the window, and whatever width the reader drags
    /// it to is kept for the next channel, within bounds that leave the video usable.
    func clampedChatWidth(_ proposed: CGFloat, windowWidth: CGFloat) -> CGFloat {
        let preferred = proposed > 0 ? proposed : windowWidth * 0.3
        let maximum = max(280, min(560, windowWidth - 320))
        return min(maximum, max(280, preferred))
    }

    /// Collapses the video area to the mini player (chat fills the screen) or
    /// restores the full video layout. Session-only: the layout is forced vertical
    /// while audio-only so chat stays primary in both orientations.
    func applyAudioOnly(_ on: Bool) {
        guard on != mode.audioOnly else { return }
        prefersFullscreen = false
        mode.setAudioOnly(on)
        updateChatOnlyButton()
        videoController?.setStreamActive(mode.streamPlays)
        Haptics.selection(store)
        applyLayoutAnimated()
    }

    /// Takes over the stream the page opens with. One that went on in sound alone while the viewer browsed goes on so where
    /// only the chat would show, and gets its picture back on any other page.
    func takeOver(_ video: VideoViewController) {
        applyExternalRoute(video.externalRoute)
        guard video.isAudioOnly else { return video.setStreamActive(mode.streamPlays) }
        guard !mode.streamPlays else { return video.setAudioOnly(false) }
        mode.setAudioOnly(true)
        updateChatOnlyButton()
        miniPlayer.setPlaying(video.isPlaying)
    }

    func installDivider() {
        guard dividerHandle.superview == nil else { return }
        view.addSubview(dividerHandle)
        NSLayoutConstraint.activate([
            dividerHandle.topAnchor.constraint(equalTo: containerStack.topAnchor),
            dividerHandle.bottomAnchor.constraint(equalTo: containerStack.bottomAnchor),
            dividerHandle.centerXAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            dividerHandle.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth)
        ])
    }

    func removeDivider() {
        dividerHandle.removeFromSuperview()
    }

    @objc func handleDividerPan(_ recognizer: UIPanGestureRecognizer) {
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

    func adjustChatColumn(by delta: CGFloat) {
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
        animateFullscreenSwitch()
    }

    var isFullscreen: Bool { isVideoFullscreen }

    var isFullscreenChatVisible: Bool { isVideoFullscreen && !fullscreenChatHidden }

    func exitFullscreen() {
        guard prefersFullscreen else { return }
        toggleFullscreen()
    }

    func applyImmersive(_ immersive: Bool) {
        videoController?.setImmersiveState(immersive)
        guard immersive != isVideoFullscreen else { return }
        isVideoFullscreen = immersive
        if immersive {
            fullscreenChatHidden = chosenFullscreenChatLayout == .glass && fullscreenSettings.overlayChatHiddenEnabled
            applyFullscreenChat(currentLayout)
            announceRememberedFullscreenSetup()
        } else {
            fullscreenChatHidden = false
            fullscreenNotice.dismiss()
            removeFullscreenChatStage()
        }
    }

    @objc func handleOverlayDoubleTap() {
        performPictureGesture(fullscreenGestures.pictureDoubleTap)
    }

    /// Whether a swipe in from the leading edge goes back, rather than bringing hidden chat in over the picture.
    var allowsSwipeBack: Bool { !leftEdgeBringsChatBack }

    /// Whether a swipe in from the left edge belongs to the hidden Overlay card coming back rather than to going back.
    private var leftEdgeBringsChatBack: Bool {
        isVideoFullscreen && fullscreenChatHidden && fullscreenGestures.edgeSwipe
            && chosenFullscreenChatLayout == .glass && fullscreenSettings.overlayChatEdge == .leading
    }

    func toggleFullscreenChat() {
        guard isVideoFullscreen else { return }
        if chosenFullscreenChatLayout == .focus, !fullscreenChatHidden {
            setFullscreenChatLayout(.page)
            return
        }
        setFullscreenChatChatHidden(!fullscreenChatHidden)
    }
}

extension ChannelViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === navigationController?.interactivePopGestureRecognizer else { return true }
        guard let navigationController else { return false }
        if leftEdgeBringsChatBack { return false }
        return navigationController.viewControllers.count > 1 && !navigationController.isBeingDismissed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === chatOverlayDoubleTap || gestureRecognizer === fullscreenFocusTap else { return true }
        if touch.isOnControl { return false }
        if let view = touch.view, let overlay = videoController?.overlay, view.isDescendant(of: overlay) {
            return overlay.acceptsBackgroundTouch(touch)
        }
        return true
    }
}

