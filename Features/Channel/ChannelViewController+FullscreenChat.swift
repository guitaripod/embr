import UIKit
import EmbrCore
import MidgarCore

/// The full-screen stage: how a stream and its chat share a window that has asked for the picture
/// alone. One of them divides the window between the two, one floats chat over the picture, one
/// floats the picture over chat, and one leaves chat a single line under the stream.
extension ChannelViewController {

    var chosenFullscreenChatLayout: FullscreenChatLayout {
        store.current.fullscreenChat.flatMap(FullscreenChatLayout.init(rawValue:))
            ?? .automatic(for: view.bounds.size)
    }

    /// Builds the full-screen stage the chosen layout, the fold and the window call for, or takes
    /// it down when the page is no longer full screen.
    func applyFullscreenChat(_ state: LayoutState) {
        guard state.arrangement == .immersive, mode.showsVideo, let chat = chatController else {
            removeFullscreenChatStage()
            return
        }
        let stage = FullscreenChatStage(
            layout: chosenFullscreenChatLayout,
            hidesChat: fullscreenChatHidden,
            composing: isChatComposing,
            backdrop: store.current.overlayChatBackdrop,
            showsComposer: store.current.overlayChatComposerShown,
            edge: store.current.overlayChatEdge,
            overlaySize: store.current.overlayChatSize,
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
        updateFullscreenChatChrome()
    }

    func removeFullscreenChatStage() {
        guard fullscreenChatStage != nil else {
            updateFullscreenChatChrome()
            return
        }
        fullscreenChatStage = nil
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
        fullscreenChatHidden = layout == .glass && store.current.overlayChatHiddenEnabled
        store.update { $0.fullscreenChat = layout.rawValue }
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
            store.update { $0.overlayChatHidden = hidden ? true : nil }
        }
        Haptics.impact(.light)
        rebuildFullscreenChat()
    }

    /// Offers the five layouts from the player's chat menu, so they are findable before the picture
    /// is full screen as well as after it, followed by the Overlay card's own options while it is in force.
    var fullscreenChatMenuActions: [UIMenuElement] {
        fullscreenChatLayoutActions + overlayChatMenuElements
    }

    /// The Overlay card's hide toggle, backdrop, side, width and message box, offered wherever its layout is in force.
    var overlayChatMenuElements: [UIMenuElement] {
        guard chosenFullscreenChatLayout == .glass else { return [] }
        let settings = store.current
        let backdrops = OverlayChatBackdrop.allCases.map { backdrop in
            UIAction(title: backdrop.title, state: backdrop == settings.overlayChatBackdrop ? .on : .off) { [weak self] _ in
                self?.setOverlayChat { $0.overlayChatOpacity = backdrop == .glass ? nil : backdrop.rawValue }
            }
        }
        let edges = OverlayChatEdge.allCases.map { edge in
            UIAction(title: edge.title, state: edge == settings.overlayChatEdge ? .on : .off) { [weak self] _ in
                self?.setOverlayChat { $0.overlayChatSide = edge == .trailing ? nil : edge.rawValue }
            }
        }
        let sizes = OverlayChatSize.allCases.map { size in
            UIAction(title: size.title, state: size == settings.overlayChatSize ? .on : .off) { [weak self] _ in
                self?.setOverlayChat { $0.overlayChatWidth = size == .standard ? nil : size.rawValue }
            }
        }
        var elements: [UIMenuElement] = [
            UIAction(
                title: String(localized: "Hide Overlay Chat"),
                image: UIImage(systemName: fullscreenChatHidden ? "rectangle.slash.fill" : "rectangle.slash"),
                state: fullscreenChatHidden ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.setFullscreenChatChatHidden(!self.fullscreenChatHidden)
            },
            UIMenu(
                title: String(localized: "Overlay Opacity"),
                subtitle: settings.overlayChatBackdrop.title,
                image: UIImage(systemName: "circle.lefthalf.filled"),
                children: backdrops
            ),
            UIMenu(
                title: String(localized: "Overlay Side"),
                subtitle: settings.overlayChatEdge.title,
                image: UIImage(systemName: "rectangle.lefthalf.inset.filled.arrow.left"),
                children: edges
            ),
            UIMenu(
                title: String(localized: "Overlay Width"),
                subtitle: settings.overlayChatSize.title,
                image: UIImage(systemName: "arrow.left.and.right"),
                children: sizes
            ),
            UIAction(
                title: String(localized: "Message Box"),
                image: UIImage(systemName: "character.cursor.ibeam"),
                state: settings.overlayChatComposerShown ? .on : .off
            ) { [weak self] _ in
                self?.setOverlayChat { $0.overlayChatComposer = $0.overlayChatComposerShown ? false : nil }
            }
        ]
        if !settings.overlayChatComposerShown, !fullscreenChatHidden {
            elements.append(UIAction(
                title: String(localized: "Send a Message"),
                image: UIImage(systemName: "square.and.pencil")
            ) { [weak self] _ in
                self?.chatController?.focusComposer()
            })
        }
        return [UIMenu(options: .displayInline, children: elements)]
    }

    private func setOverlayChat(_ change: (inout Settings) -> Void) {
        store.update(change)
        Haptics.selection()
        rebuildFullscreenChat()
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
        updateFullscreenChatChromeVisibility()
    }

    /// The chip and the ticker come and go with the player's own controls, which hold the same
    /// corners, so neither ever sits on top of them.
    func updateFullscreenChatChromeVisibility(controlsVisible: Bool? = nil) {
        let controlsVisible = controlsVisible ?? videoController?.overlay.controlsVisible ?? true
        let shows = isVideoFullscreen && !controlsVisible && !fullscreenChatControl.isHidden
        fullscreenChatControl.setPresented(shows, animated: true)
        let ticker = isVideoFullscreen && fullscreenChatStage?.layout == .ticker && !fullscreenChatHidden
        chatTicker.isHidden = !ticker
        chatTickerBottom?.constant = controlsVisible ? -70 : -12
    }

    private func buildFullscreenChat(_ stage: FullscreenChatStage, chat: ChatViewController) {
        clearFullscreenChat(restoring: false)
        fullscreenStageView.layout = stage.layout
        fullscreenStageView.hidesChat = stage.hidesChat
        fullscreenStageView.fold = stage.fold
        fullscreenStageView.overlayEdge = stage.edge
        fullscreenStageView.overlayScale = stage.overlaySize.scale
        fullscreenStageView.chatWidth = FullscreenChatLayout.columnWidth(chatColumnWidth, windowWidth: stage.size.width)
        fullscreenStageView.band = chatBandHeight > 0
            ? clampedChatBandHeight(chatBandHeight)
            : FullscreenChatLayout.bandHeight(for: stage.size.height)
        if stage.composing, stage.layout == .band {
            fullscreenStageView.band = max(fullscreenStageView.band, stage.size.height * 0.55)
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
        chat.setHidesIdleComposer(stage.layout == .glass && !stage.showsComposer)
        placeEventCard(in: fullscreenStageView.chatPane)
        placeFullscreenChatControl(
            in: stage.layout == .ticker ? nil : fullscreenStageView.chatPane,
            onSeam: stage.layout == .band
        )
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
            if stage.size.width > stage.size.height { installFullscreenDivider() }
        case .band:
            installFullscreenDivider()
        }
        view.bringSubviewToFront(fullscreenChatControl)
        fullscreenStageView.setNeedsLayout()
        fullscreenStageView.layoutIfNeeded()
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
        if let chat = chatController {
            chat.setHidesIdleComposer(false)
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
        let trailing = host == nil
            ? fullscreenChatControl.trailingAnchor.constraint(equalTo: target.safeAreaLayoutGuide.trailingAnchor, constant: -10)
            : fullscreenChatControl.trailingAnchor.constraint(equalTo: target.trailingAnchor, constant: -10)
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
        host.layer.cornerRadius = 22
        host.layer.cornerCurve = .continuous
        host.clipsToBounds = true
        host.layer.borderWidth = chosen.drawsEdge ? 0.5 : 0
        host.overrideUserInterfaceStyle = .dark
        host.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        let backdrop = Self.overlayBackdrop(chosen)
        host.insertSubview(backdrop, at: 0)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: host.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        glassBackdrop = backdrop
    }

    /// Glass as the card has always had it, or a plain dark film at the chosen strength: a visual
    /// effect cannot be faded, so anything short of glass is a film the picture shows through unblurred.
    private static func overlayBackdrop(_ backdrop: OverlayChatBackdrop) -> UIView {
        guard backdrop != .glass else {
            return Glass.view(cornerRadius: 0, tint: UIColor.black.withAlphaComponent(0.45))
        }
        let film = UIView()
        film.translatesAutoresizingMaskIntoConstraints = false
        film.isUserInteractionEnabled = false
        film.backgroundColor = UIColor.black.withAlphaComponent(backdrop.dimming)
        return film
    }

    private func installTicker(chat: ChatViewController) {
        chat.view.backgroundColor = .clear
        fullscreenStageView.addSubview(chatTicker)
        fullscreenStageView.bringSubviewToFront(chatTicker)
        let bottom = chatTicker.bottomAnchor.constraint(equalTo: fullscreenStageView.safeAreaLayoutGuide.bottomAnchor, constant: -12)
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
            column?.setDragging(true)
            band?.setDragging(true)
        case .changed:
            let translation = recognizer.translation(in: view)
            if vertical {
                fullscreenStageView.chatWidth = FullscreenChatLayout.columnWidth(
                    bandDragStart - translation.x,
                    windowWidth: view.bounds.width
                )
            } else {
                fullscreenStageView.band = clampedChatBandHeight(bandDragStart - translation.y)
            }
        default:
            column?.setDragging(false)
            band?.setDragging(false)
            chatColumnWidth = FullscreenChatLayout.columnWidth(fullscreenStageView.chatWidth, windowWidth: view.bounds.width)
            UserDefaults.standard.set(Double(chatColumnWidth), forKey: Self.chatColumnWidthKey)
            chatBandHeight = fullscreenStageView.band
            UserDefaults.standard.set(Double(chatBandHeight), forKey: Self.chatBandHeightKey)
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

