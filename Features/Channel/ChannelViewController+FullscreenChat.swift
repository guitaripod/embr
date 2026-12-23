import UIKit
import EmbrCore
import MidgarCore

/// The full-screen stage: how a stream and its chat share a window that has asked for the picture
/// alone. One of them divides the window between the two, one floats chat over the picture, one
/// floats the picture over chat, and one leaves chat a single line under the stream.
extension ChannelViewController {

    var chosenFullscreenChatLayout: FullscreenChatLayout {
        fullscreenSettings.fullscreenChat.flatMap(FullscreenChatLayout.init(rawValue:))
            ?? .automatic(for: view.bounds.size)
    }

    /// The settings with this channel's remembered full-screen setup in place of the defaults, while the viewer keeps
    /// Remember Per Channel on and has set this channel up.
    var fullscreenSettings: Settings {
        rememberedFullscreenSetup.map { $0.applied(to: store.current) } ?? store.current
    }

    private var rememberedFullscreenSetup: FullscreenSetup? {
        guard store.current.remembersFullscreenPerChannelEnabled else { return nil }
        return fullscreenMemory.setup(for: broadcasterID)
    }

    /// Makes a full-screen chat change for this channel, remembered for it while Remember Per Channel is on, and for
    /// every channel the viewer has not set up, as the defaults in Settings.
    private func updateFullscreenSetup(_ change: (inout Settings) -> Void) {
        if store.current.remembersFullscreenPerChannelEnabled {
            let first = fullscreenMemory.setup(for: broadcasterID) == nil
            var effective = fullscreenSettings
            change(&effective)
            fullscreenMemory.remember(FullscreenSetup(effective), for: broadcasterID)
            if first { announceFirstRememberedSetup() }
        }
        store.update(change)
    }

    /// Tells the viewer, the first time they change the layout on a channel, that Embr keeps it for that channel; the
    /// very first time ever it also says where to turn it off.
    private func announceFirstRememberedSetup() {
        hasAnnouncedFullscreenSetup = true
        let explainedKey = "channel.fullscreenSetups.explained"
        let explained = UserDefaults.standard.bool(forKey: explainedKey)
        UserDefaults.standard.set(true, forKey: explainedKey)
        fullscreenNotice.show(
            explained
                ? String(localized: "Layout saved for \(broadcasterName)")
                : String(localized: "Embr will remember this layout for \(broadcasterName). Turn it off in Settings › Full Screen."),
            for: explained ? 2.6 : 5
        )
    }

    /// Says once a visit, as the picture goes full screen, that the layout in force is the one kept for this channel.
    func announceRememberedFullscreenSetup() {
        guard !hasAnnouncedFullscreenSetup, rememberedFullscreenSetup != nil else { return }
        hasAnnouncedFullscreenSetup = true
        fullscreenNotice.show(String(localized: "Your layout for \(broadcasterName)"), for: 2.6)
    }

    /// Drops this channel's remembered setup, so it opens full screen with the defaults from Settings again.
    private func forgetFullscreenSetup() {
        fullscreenMemory.forget(broadcasterID)
        chatController?.endComposing()
        fullscreenChatHidden = chosenFullscreenChatLayout == .glass && fullscreenSettings.overlayChatHiddenEnabled
        Haptics.selection()
        fullscreenNotice.show(String(localized: "\(broadcasterName) uses your default layout"), for: 2.6)
        rebuildFullscreenChat()
    }

    /// The chip's and the chat menu's last section while this channel has a remembered setup: what it is, and the way
    /// back to the defaults.
    private var rememberedSetupMenuElements: [UIMenuElement] {
        guard rememberedFullscreenSetup != nil else { return [] }
        let forget = UIAction(
            title: String(localized: "Use Default Layout"),
            image: UIImage(systemName: "arrow.uturn.backward")
        ) { [weak self] _ in self?.forgetFullscreenSetup() }
        return [UIMenu(title: String(localized: "Saved for \(broadcasterName)"), options: .displayInline, children: [forget])]
    }

    /// What the chip's menu offers after the layouts.
    var fullscreenChatExtraMenuElements: [UIMenuElement] {
        overlayChatMenuElements + rememberedSetupMenuElements
    }

    /// Builds the full-screen stage the chosen layout, the fold and the window call for, or takes
    /// it down when the page is no longer full screen.
    func applyFullscreenChat(_ state: LayoutState) {
        fullscreenStageView.gestures = fullscreenGestures
        fullscreenStageView.overlayBackdrop = fullscreenSettings.overlayChatBackdrop
        guard state.arrangement == .immersive, mode.showsVideo, let chat = chatController else {
            removeFullscreenChatStage()
            return
        }
        let stage = FullscreenChatStage(
            layout: chosenFullscreenChatLayout,
            hidesChat: fullscreenChatHidden,
            composing: isChatComposing,
            backdrop: fullscreenSettings.overlayChatBackdrop,
            showsComposer: fullscreenSettings.overlayChatComposerShown,
            edge: fullscreenSettings.overlayChatEdge,
            overlaySize: fullscreenSettings.overlayChatSize,
            overlayWidth: fullscreenSettings.overlayChatWidthPoint ?? 0,
            fold: Fold.region(in: view),
            size: view.bounds.size,
            chat: ObjectIdentifier(chat)
        )
        guard stage != fullscreenChatStage else {
            updateFullscreenChatChrome()
            return
        }
        fullscreenChatStage = stage
        buildFullscreenChat(stage, chat: chat)
        fullscreenChromeFader.wake()
        updateFullscreenChatChrome()
    }

    func removeFullscreenChatStage() {
        guard fullscreenChatStage != nil else {
            updateFullscreenChatChrome()
            return
        }
        fullscreenChatStage = nil
        fullscreenStageView.pictureZoomed = false
        videoController?.setPictureFills(false)
        clearFullscreenChat(restoring: true)
        updateFullscreenChatChrome()
    }

    /// Rebuilds the stage inside an animation, keeping whichever configuration the viewer picked.
    func rebuildFullscreenChat(animated: Bool = true) {
        let changes = {
            self.applyFullscreenChat(self.currentLayout)
            self.view.layoutIfNeeded()
        }
        guard animated, !Motion.reduced, view.window != nil else {
            changes()
            return
        }
        UIView.animate(
            withDuration: 0.28,
            delay: 0,
            options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState],
            animations: changes
        )
    }

    func stepFullscreenChatLayout() {
        guard isVideoFullscreen else { return }
        if fullscreenChatHidden {
            setFullscreenChatChatHidden(false)
            return
        }
        setFullscreenChatLayout(chosenFullscreenChatLayout.next)
    }

    func setFullscreenChatLayout(_ layout: FullscreenChatLayout) {
        chatController?.endComposing()
        updateFullscreenSetup { $0.fullscreenChat = layout.rawValue }
        fullscreenChatHidden = layout == .glass && fullscreenSettings.overlayChatHiddenEnabled
        Haptics.selection()
        rebuildFullscreenChat()
    }

    /// Hides or shows the full-screen chat. In the Overlay layout the choice is kept in Settings, so the card stays
    /// hidden whenever Overlay comes back; the other layouts hide chat for this viewing only.
    func setFullscreenChatChatHidden(_ hidden: Bool) {
        guard hidden != fullscreenChatHidden else { return }
        fullscreenChatHidden = hidden
        if hidden { chatController?.endComposing() }
        if chosenFullscreenChatLayout == .glass {
            updateFullscreenSetup { $0.overlayChatHidden = hidden ? true : nil }
        }
        Haptics.impact(.light)
        rebuildFullscreenChat()
    }

    /// Offers the five layouts from the player's chat menu, so they are findable before the picture
    /// is full screen as well as after it, followed by the Overlay card's own options while it is in force.
    var fullscreenChatMenuActions: [UIMenuElement] {
        fullscreenChatLayoutActions + fullscreenChatExtraMenuElements
    }

    /// The Overlay card's hide toggle, backdrop, side, width and message box, offered wherever its layout is in force.
    var overlayChatMenuElements: [UIMenuElement] {
        guard chosenFullscreenChatLayout == .glass else { return [] }
        return OverlayChatMenu.elements(
            settings: fullscreenSettings,
            hidden: fullscreenChatHidden,
            canCompose: true,
            onToggleHidden: { [weak self] in
                guard let self else { return }
                self.setFullscreenChatChatHidden(!self.fullscreenChatHidden)
            },
            onSendMessage: { [weak self] in self?.chatController?.focusComposer() },
            onChange: { [weak self] change in self?.setOverlayChat(change) }
        )
    }

    private func setOverlayChat(_ change: (inout Settings) -> Void) {
        updateFullscreenSetup(change)
        Haptics.selection()
        rebuildFullscreenChat()
    }

    /// An Overlay change a gesture made, which has already answered with its own haptic.
    func updateOverlaySetup(_ change: (inout Settings) -> Void) {
        updateFullscreenSetup(change)
        rebuildFullscreenChat()
    }

    /// Keeps the backdrop a drag on the handle left; the card already shows it, so nothing is built again.
    func commitOverlayBackdrop(_ backdrop: OverlayChatBackdrop) {
        updateFullscreenSetup { $0.overlayChatOpacity = backdrop.stored }
    }

    func commitOverlayChatWidth(_ width: CGFloat) {
        updateFullscreenSetup { $0.overlayChatWidthPoints = Double(width) }
        Haptics.selection()
    }

    private var fullscreenChatLayoutActions: [UIAction] {
        FullscreenChatLayout.allCases.map { candidate in
            UIAction(
                title: candidate.title,
                image: UIImage(systemName: candidate.symbol),
                state: candidate == chosenFullscreenChatLayout ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                if !self.prefersFullscreen { self.toggleFullscreen() }
                self.setFullscreenChatLayout(candidate)
            }
        }
    }

    /// Keeps the chip showing the layout in force, and out of a page that is not full screen.
    func updateFullscreenChatChrome() {
        let fullscreen = currentLayout.arrangement == .immersive && mode.showsVideo && chatController != nil
        fullscreenChatControl.isHidden = !fullscreen
        guard fullscreen else {
            chatTicker.isHidden = true
            return
        }
        fullscreenChatControl.apply(layout: chosenFullscreenChatLayout, chatHidden: fullscreenChatHidden)
        view.bringSubviewToFront(fullscreenChatControl)
        view.bringSubviewToFront(fullscreenNotice)
        updateFullscreenChatChromeVisibility()
    }

    /// The chip and the ticker come and go with the player's own controls, which hold the same
    /// corners, so neither ever sits on top of them. The chip and the Overlay card's handle also fade once the viewer
    /// has left the window alone for a moment, and a touch anywhere brings them back.
    func updateFullscreenChatChromeVisibility(controlsVisible: Bool? = nil) {
        let controlsVisible = controlsVisible ?? videoController?.overlay.controlsVisible ?? true
        let awake = fullscreenChromeFader.isAwake
        fullscreenStageView.setOverlayResizeHandleRevealed(awake, animated: true)
        let shows = isVideoFullscreen && !controlsVisible && awake && !fullscreenChatControl.isHidden
        fullscreenChatControl.setPresented(shows, animated: true)
        let ticker = isVideoFullscreen && fullscreenChatStage?.layout == .ticker && !fullscreenChatHidden
        chatTicker.isHidden = !ticker
        chatTickerBottom?.constant = controlsVisible ? -tickerRise : -12
    }

    /// How far above the screen's foot the line of chat stands while the player's controls show: clear of its scrub bar
    /// and buttons.
    private var tickerRise: CGFloat {
        guard let overlay = videoController?.overlay, let controls = overlay.controlFrames.first?.height, controls > 0 else { return 84 }
        return max(12, controls - overlay.safeAreaInsets.bottom + 6)
    }

    private func buildFullscreenChat(_ stage: FullscreenChatStage, chat: ChatViewController) {
        clearFullscreenChat(restoring: false)
        fullscreenStageView.layout = stage.layout
        fullscreenStageView.hidesChat = stage.hidesChat
        fullscreenStageView.fold = stage.fold
        fullscreenStageView.overlayEdge = stage.edge
        fullscreenStageView.overlayScale = stage.overlaySize.scale
        fullscreenStageView.overlayWidth = stage.overlayWidth
        fullscreenStageView.chatWidth = FullscreenChatLayout.columnWidth(chatColumnWidth, windowWidth: stage.size.width)
        fullscreenStageView.band = chatBandHeight > 0
            ? clampedChatBandHeight(chatBandHeight)
            : FullscreenChatLayout.bandHeight(for: stage.size.height)
        if stage.composing, stage.layout == .band {
            fullscreenStageView.band = max(fullscreenStageView.band, stage.size.height * 0.55, writingBand(in: stage.size.height))
        }
        view.addSubview(fullscreenStageView)
        fullscreenChatConstraints = [
            fullscreenStageView.topAnchor.constraint(equalTo: view.topAnchor),
            fullscreenStageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fullscreenStageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fullscreenStageView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ]
        NSLayoutConstraint.activate(fullscreenChatConstraints)
        containerStack.isHidden = true
        installVideo(in: fullscreenStageView.videoPane)
        let chatInset: CGFloat = stage.layout == .band ? 0 : 8
        installChat(chat, in: fullscreenStageView.chatPane, topInset: chatInset)
        chat.view.backgroundColor = Theme.background
        chat.setComposerDock(stage.layout == .glass ? .inline : .foot)
        chat.setHidesIdleComposer(stage.layout == .glass && !stage.showsComposer)
        placeEventCard(in: fullscreenStageView.chatPane)
        let hasPane = stage.layout != .ticker && !stage.hidesChat
        placeFullscreenChatControl(in: hasPane ? fullscreenStageView.chatPane : nil, onSeam: hasPane && stage.layout == .band)
        fullscreenStageView.chatPane.alpha = stage.hidesChat || stage.layout == .ticker ? 0 : 1
        switch stage.layout {
        case .glass:
            installGlass(on: fullscreenStageView.chatPane, chat: chat, backdrop: stage.backdrop)
        case .focus:
            fullscreenStageView.videoPane.layer.cornerRadius = 18
            fullscreenStageView.videoPane.layer.cornerCurve = .continuous
            fullscreenStageView.videoPane.layer.borderWidth = 1
            fullscreenStageView.videoPane.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
            fullscreenStageView.bringSubviewToFront(fullscreenStageView.videoPane)
            videoController?.setMiniPlayerMode(true)
            fullscreenStageView.videoPane.addGestureRecognizer(fullscreenFocusTap)
        case .ticker:
            installTicker(chat: chat)
        case .page:
            if hasPane, stage.size.width > stage.size.height { installFullscreenDivider() }
        case .band:
            if hasPane { installFullscreenDivider() }
        }
        view.bringSubviewToFront(fullscreenChatControl)
        fullscreenStageView.setNeedsLayout()
        fullscreenStageView.layoutIfNeeded()
        applyPictureZoom(fullscreenStageView.pictureZoomed, announce: false)
    }

    @objc func expandFocusedPicture() {
        setFullscreenChatLayout(.page)
    }

    /// Takes every part of the stage back down: the chat returns to its column and the picture to
    /// the page, ready for whichever layout comes next.
    private func clearFullscreenChat(restoring: Bool) {
        NSLayoutConstraint.deactivate(fullscreenChatConstraints)
        fullscreenChatConstraints.removeAll()
        removeFullscreenChatDivider()
        chatTicker.removeFromSuperview()
        chatTickerBottom = nil
        glassBackdrop?.removeFromSuperview()
        glassBackdrop = nil
        fullscreenStageView.videoPane.removeGestureRecognizer(fullscreenFocusTap)
        NSLayoutConstraint.deactivate(fullscreenChatControlConstraints)
        fullscreenChatControlConstraints = []
        fullscreenStageView.videoPane.layer.cornerRadius = 0
        fullscreenStageView.videoPane.layer.borderWidth = 0
        fullscreenStageView.bringSubviewToFront(fullscreenStageView.chatPane)
        fullscreenStageView.chatPane.alpha = 1
        fullscreenStageView.chatPane.layer.cornerRadius = 0
        fullscreenStageView.chatPane.clipsToBounds = false
        fullscreenStageView.chatPane.layer.borderWidth = 0
        fullscreenStageView.chatPane.overrideUserInterfaceStyle = .unspecified
        videoController?.setMiniPlayerMode(false)
        guard restoring else { return }
        containerStack.isHidden = false
        restoreVideo()
        videoController?.overlay.room.setCover(PictureCover())
        if let chat = chatController {
            chat.setHidesIdleComposer(false)
            chat.setComposerDock(.foot)
            installChat(chat, in: chatContainer)
            chat.view.backgroundColor = Theme.background
        }
        placeEventCard(in: chatContainer)
        fullscreenStageView.removeFromSuperview()
    }

    /// The chip holds the chat's own corner: over the chat's top-right where there is a chat pane,
    /// and at the window's when the chat is a single line or hidden.
    private func placeFullscreenChatControl(in host: UIView?, onSeam: Bool) {
        NSLayoutConstraint.deactivate(fullscreenChatControlConstraints)
        let target: UIView = host ?? view
        let vertical: NSLayoutConstraint = onSeam
            ? fullscreenChatControl.centerYAnchor.constraint(equalTo: target.topAnchor)
            : fullscreenChatControl.topAnchor.constraint(equalTo: target.safeAreaLayoutGuide.topAnchor, constant: 10)
        let trailing = fullscreenChatControl.trailingAnchor.constraint(equalTo: target.safeAreaLayoutGuide.trailingAnchor, constant: -10)
        fullscreenChatControlConstraints = [vertical, trailing]
        NSLayoutConstraint.activate(fullscreenChatControlConstraints)
    }

    private func installVideo(in host: UIView) {
        guard videoContainer.superview !== host else { return }
        host.addSubview(videoContainer)
        videoContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            videoContainer.topAnchor.constraint(equalTo: host.topAnchor),
            videoContainer.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            videoContainer.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            videoContainer.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
    }

    private func restoreVideo() {
        guard videoContainer.superview !== mainColumn else { return }
        mainColumn.insertArrangedSubview(videoContainer, at: 0)
    }

    private func installChat(_ chat: ChatViewController, in host: UIView, topInset: CGFloat = 0) {
        guard chat.view.superview !== host else { return }
        host.addSubview(chat.view)
        chat.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            chat.view.topAnchor.constraint(equalTo: host.topAnchor, constant: topInset),
            chat.view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            chat.view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            chat.view.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
    }

    private func installGlass(on host: UIView, chat: ChatViewController, backdrop chosen: OverlayChatBackdrop) {
        chat.view.backgroundColor = .clear
        glassBackdrop = OverlayChatCardStyle.install(on: host, backdrop: chosen)
    }

    private func installTicker(chat: ChatViewController) {
        chat.view.backgroundColor = .clear
        fullscreenStageView.addSubview(chatTicker)
        fullscreenStageView.bringSubviewToFront(chatTicker)
        let foot = fullscreenChatStage?.fold == nil ? fullscreenStageView.safeAreaLayoutGuide.bottomAnchor : fullscreenStageView.videoPane.safeAreaLayoutGuide.bottomAnchor
        let bottom = chatTicker.bottomAnchor.constraint(equalTo: foot, constant: -12)
        chatTickerBottom = bottom
        let constraints = [
            chatTicker.leadingAnchor.constraint(equalTo: fullscreenStageView.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            chatTicker.trailingAnchor.constraint(equalTo: fullscreenStageView.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            bottom,
            chatTicker.heightAnchor.constraint(equalToConstant: ChatTickerView.height)
        ]
        NSLayoutConstraint.activate(constraints)
        if let newest = chat.newestVisibleMessage {
            chatTicker.show(ChatTickerContent(message: newest), animated: false)
        }
    }

    private func installFullscreenDivider() {
        removeFullscreenChatDivider()
        let vertical = fullscreenChatStage?.layout == .page && view.bounds.width > view.bounds.height
        if vertical {
            view.addSubview(fullscreenPageDivider)
            let constraints = [
                fullscreenPageDivider.topAnchor.constraint(equalTo: fullscreenStageView.chatPane.topAnchor),
                fullscreenPageDivider.bottomAnchor.constraint(equalTo: fullscreenStageView.chatPane.bottomAnchor),
                fullscreenPageDivider.centerXAnchor.constraint(equalTo: fullscreenStageView.chatPane.leadingAnchor),
                fullscreenPageDivider.widthAnchor.constraint(equalToConstant: ColumnDividerView.hitWidth)
            ]
            NSLayoutConstraint.activate(constraints)
            fullscreenChatConstraints.append(contentsOf: constraints)
        } else {
            view.addSubview(bandDivider)
            let constraints = [
                bandDivider.leadingAnchor.constraint(equalTo: fullscreenStageView.chatPane.leadingAnchor),
                bandDivider.trailingAnchor.constraint(equalTo: fullscreenStageView.chatPane.trailingAnchor),
                bandDivider.centerYAnchor.constraint(equalTo: fullscreenStageView.chatPane.topAnchor),
                bandDivider.heightAnchor.constraint(equalToConstant: BandDividerView.hitHeight)
            ]
            NSLayoutConstraint.activate(constraints)
            fullscreenChatConstraints.append(contentsOf: constraints)
        }
    }

    private func removeFullscreenChatDivider() {
        fullscreenPageDivider.removeFromSuperview()
        bandDivider.removeFromSuperview()
    }

    /// The band's height while the viewer writes: the keyboard, the composer and a line of chat above it, with the
    /// picture keeping at least a strip. On a phone turned sideways the band's usual share left the composer under
    /// the keyboard.
    private func writingBand(in height: CGFloat) -> CGFloat {
        guard keyboardCover > 0 else { return 0 }
        let wanted = keyboardCover + ChatMetrics.footComposerHeight + ChatMetrics.footComposerInset * 2 + ChatMetrics.bandLineWhileWriting
        return min(height - ChatMetrics.bandPictureWhileWriting, wanted)
    }

    /// The keyboard says how tall it is only as it moves, so the band follows its frame while the viewer writes.
    func observeKeyboardForChatBand() {
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil) // duo-audit:ignore sizes the full-screen chat band while writing; the composer follows keyboardLayoutGuide
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let info = notification.userInfo,
              let frame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, // duo-audit:ignore reads the keyboard's height for the band, not to avoid it
              let screen = view.window?.windowScene?.screen else { return }
        keyboardCover = max(0, view.bounds.maxY - view.convert(frame, from: screen.coordinateSpace).minY)
        guard let stage = fullscreenChatStage, stage.layout == .band, stage.composing else { return }
        let band = writingBand(in: view.bounds.height)
        guard band > fullscreenStageView.band + 0.5 else { return }
        fullscreenStageView.band = band
        let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let curve = info[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 7
        UIView.animate(withDuration: duration, delay: 0, options: UIView.AnimationOptions(rawValue: curve << 16)) {
            self.fullscreenStageView.layoutIfNeeded()
        }
    }

    func clampedChatBandHeight(_ proposed: CGFloat) -> CGFloat {
        let maximum = min(430, view.bounds.height * 0.62)
        return min(maximum, max(150, proposed))
    }

    @objc func handleFullscreenDividerPan(_ recognizer: UIPanGestureRecognizer) {
        let vertical = recognizer.view === fullscreenPageDivider
        let column = recognizer.view as? ColumnDividerView
        let band = recognizer.view as? BandDividerView
        switch recognizer.state {
        case .began:
            bandDragStart = vertical ? fullscreenStageView.chatWidth : fullscreenStageView.band
            dividerArmed = false
            column?.setDragging(true)
            band?.setDragging(true)
        case .changed:
            let translation = recognizer.translation(in: view)
            let pull: (shown: CGFloat, overshoot: CGFloat, armed: Bool)
            if vertical {
                let smallest = FullscreenChatLayout.columnWidth(0, windowWidth: view.bounds.width, smallest: true)
                pull = dividerOvershoot(proposed: bandDragStart - translation.x, smallest: smallest)
                fullscreenStageView.chatWidth = pull.overshoot > 0
                    ? pull.shown
                    : FullscreenChatLayout.columnWidth(bandDragStart - translation.x, windowWidth: view.bounds.width)
            } else {
                pull = dividerOvershoot(proposed: bandDragStart - translation.y, smallest: clampedChatBandHeight(0))
                fullscreenStageView.band = pull.overshoot > 0 ? pull.shown : clampedChatBandHeight(bandDragStart - translation.y)
            }
            setDividerArmed(pull.armed, column: column, band: band)
        default:
            column?.setDragging(false)
            band?.setDragging(false)
            let translation = recognizer.translation(in: view)
            let velocity = recognizer.velocity(in: view)
            let overshoot = vertical
                ? FullscreenChatLayout.columnWidth(0, windowWidth: view.bounds.width, smallest: true) - (bandDragStart - translation.x)
                : clampedChatBandHeight(0) - (bandDragStart - translation.y)
            fullscreenStageView.chatPane.alpha = 1
            if recognizer.state == .ended, FullscreenGestureMath.dragHides(
                overshoot: Double(overshoot),
                velocityTowardEdge: Double(vertical ? velocity.x : velocity.y),
                enabled: fullscreenGestures.handleDragToHide
            ) {
                if vertical { fullscreenStageView.chatWidth = bandDragStart } else { fullscreenStageView.band = bandDragStart }
                setFullscreenChatChatHidden(true)
                return
            }
            let settledWidth = FullscreenChatLayout.columnWidth(fullscreenStageView.chatWidth, windowWidth: view.bounds.width)
            let settledBand = clampedChatBandHeight(fullscreenStageView.band)
            UIView.animate(withDuration: Motion.reduced ? 0 : 0.35, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.3, options: [.allowUserInteraction]) {
                if vertical { self.fullscreenStageView.chatWidth = settledWidth } else { self.fullscreenStageView.band = settledBand }
                self.fullscreenStageView.layoutIfNeeded()
            }
            if vertical {
                chatColumnWidth = settledWidth
                UserDefaults.standard.set(Double(chatColumnWidth), forKey: Self.chatColumnWidthKey)
            } else {
                chatBandHeight = settledBand
                UserDefaults.standard.set(Double(chatBandHeight), forKey: Self.chatBandHeightKey)
            }
        }
    }

    /// Dims the chat and answers with a firmer tap once a pull on a seam has gone far enough to put chat away.
    private func setDividerArmed(_ armed: Bool, column: ColumnDividerView?, band: BandDividerView?) {
        guard armed != dividerArmed else { return }
        dividerArmed = armed
        Haptics.impact(armed ? .medium : .light)
        UIView.animate(withDuration: 0.15) {
            self.fullscreenStageView.chatPane.alpha = armed ? 0.4 : 1
        }
    }

    func adjustFullscreenChatWidth(by delta: CGFloat) {
        fullscreenStageView.chatWidth = FullscreenChatLayout.columnWidth(
            fullscreenStageView.chatWidth + delta,
            windowWidth: view.bounds.width
        )
        chatColumnWidth = fullscreenStageView.chatWidth
        UserDefaults.standard.set(Double(chatColumnWidth), forKey: Self.chatColumnWidthKey)
    }

    func adjustChatBand(by delta: CGFloat) {
        fullscreenStageView.band = clampedChatBandHeight(fullscreenStageView.band + delta)
        chatBandHeight = fullscreenStageView.band
        UserDefaults.standard.set(Double(chatBandHeight), forKey: Self.chatBandHeightKey)
    }
}

