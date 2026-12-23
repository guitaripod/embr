import UIKit
import EmbrCore

/// The VOD page's full screen: the picture takes the window, the chat replay floats over it as the
/// Overlay card with the same look and choices as a live stream's, and the title chrome keeps out
/// of sight until a tap brings the player's controls up.
extension VODViewController {
    private var overlayBaseWidth: CGFloat {
        let stored = UserDefaults.standard.double(forKey: ChannelViewController.chatColumnWidthKey)
        return stored > 0 ? CGFloat(stored) : 0
    }

    func enterFullscreen() {
        NSLayoutConstraint.deactivate(layoutConstraints)
        layoutConstraints = []
        overlayChatHidden = SettingsStore.shared.current.overlayChatHiddenEnabled
        overlayStageView.layout = .glass
        overlayStageView.translatesAutoresizingMaskIntoConstraints = false
        if overlayStageView.superview == nil {
            view.insertSubview(overlayStageView, at: 0)
            overlayConstraints = [
                overlayStageView.topAnchor.constraint(equalTo: view.topAnchor),
                overlayStageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                overlayStageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                overlayStageView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ]
            NSLayoutConstraint.activate(overlayConstraints)
        }
        hostPanesInOverlayStage()
        overlayStageView.onOverlayWidthChange = { [weak self] width in
            self?.commitOverlayWidth(width)
        }
        overlayStageView.onOverlayResizeActivity = { [weak self] in self?.overlayChromeFader.wake() }
        overlayStageView.onPictureCovered = { [weak self] cover in
            self?.video.overlay.room.setCover(cover)
            self?.chromeRoom.setCover(cover)
        }
        overlayChromeFader.wake()
        applyOverlayStageConfiguration(reapplyBackdrop: true)
        video.setImmersiveState(true)
        video.setBackButtonHidden(true)
        video.setTopInset(PlayerChromeView.bandHeight)
        playerChrome.isHidden = false
        playerChrome.setVisible(false, animated: false)
        overlayControl.setPresented(false, animated: false)
        view.bringSubviewToFront(playerChrome)
        view.bringSubviewToFront(overlayControl)
        navigationController?.setNavigationBarHidden(true, animated: true)
        (tabBarController as? RootTabBarController)?.beginPlayback()
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        video.overlay.hideControls()
        updateOverlayChromeVisibility(controlsVisible: video.overlay.controlsVisible)
    }

    func leaveFullscreen() {
        NSLayoutConstraint.deactivate(paneConstraints)
        paneConstraints = []
        glassBackdrop?.removeFromSuperview()
        glassBackdrop = nil
        OverlayChatCardStyle.reset(chatContainer)
        chatContainer.backgroundColor = Theme.background
        chat?.view.backgroundColor = Theme.background
        videoContainer.removeFromSuperview()
        chatContainer.removeFromSuperview()
        view.addSubview(videoContainer)
        view.addSubview(chatContainer)
        overlayStageView.pictureZoomed = false
        video.overlay.room.setCover(PictureCover())
        chromeRoom.setCover(PictureCover())
        video.setPictureFills(false)
        overlayStageView.removeFromSuperview()
        NSLayoutConstraint.deactivate(overlayConstraints)
        overlayConstraints = []
        video.setImmersiveState(false)
        video.setBackButtonHidden(false)
        video.setTopInset(0)
        playerChrome.isHidden = true
        playerChrome.setVisible(false, animated: false)
        overlayControl.setPresented(false, animated: false)
        navigationController?.setNavigationBarHidden(false, animated: true)
        (tabBarController as? RootTabBarController)?.endPlayback()
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    private func hostPanesInOverlayStage() {
        videoContainer.removeFromSuperview()
        chatContainer.removeFromSuperview()
        overlayStageView.videoPane.addSubview(videoContainer)
        overlayStageView.chatPane.addSubview(chatContainer)
        videoContainer.translatesAutoresizingMaskIntoConstraints = false
        chatContainer.translatesAutoresizingMaskIntoConstraints = false
        paneConstraints = [
            videoContainer.topAnchor.constraint(equalTo: overlayStageView.videoPane.topAnchor),
            videoContainer.leadingAnchor.constraint(equalTo: overlayStageView.videoPane.leadingAnchor),
            videoContainer.trailingAnchor.constraint(equalTo: overlayStageView.videoPane.trailingAnchor),
            videoContainer.bottomAnchor.constraint(equalTo: overlayStageView.videoPane.bottomAnchor),
            chatContainer.topAnchor.constraint(equalTo: overlayStageView.chatPane.topAnchor),
            chatContainer.leadingAnchor.constraint(equalTo: overlayStageView.chatPane.leadingAnchor),
            chatContainer.trailingAnchor.constraint(equalTo: overlayStageView.chatPane.trailingAnchor),
            chatContainer.bottomAnchor.constraint(equalTo: overlayStageView.chatPane.bottomAnchor)
        ]
        NSLayoutConstraint.activate(paneConstraints)
    }

    func applyOverlayStageConfiguration(reapplyBackdrop: Bool) {
        guard isFullscreenApplied else { return }
        let settings = SettingsStore.shared.current
        overlayStageView.hidesChat = overlayChatHidden
        updateOverlayStageGeometry()
        if reapplyBackdrop {
            glassBackdrop?.removeFromSuperview()
            glassBackdrop = nil
            chatContainer.backgroundColor = .clear
            chat?.view.backgroundColor = .clear
            glassBackdrop = OverlayChatCardStyle.install(on: chatContainer, backdrop: settings.overlayChatBackdrop)
        }
        view.bringSubviewToFront(playerChrome)
        view.bringSubviewToFront(overlayControl)
        updateOverlayChromeVisibility(controlsVisible: video.overlay.controlsVisible)
    }

    func updateOverlayStageGeometry() {
        guard isFullscreenApplied else { return }
        let settings = SettingsStore.shared.current
        overlayStageView.layout = .glass
        overlayStageView.gestures = settings.fullscreenGestures
        overlayStageView.overlayBackdrop = settings.overlayChatBackdrop
        overlayStageView.hidesChat = overlayChatHidden
        overlayStageView.overlayEdge = settings.overlayChatEdge
        overlayStageView.overlayScale = settings.overlayChatSize.scale
        overlayStageView.overlayWidth = settings.overlayChatWidthPoint ?? 0
        overlayStageView.fold = Fold.region(in: view)
        overlayStageView.chatWidth = FullscreenChatLayout.columnWidth(overlayBaseWidth, windowWidth: view.bounds.width)
        overlayStageView.setNeedsLayout()
    }

    func updateOverlayChromeVisibility(controlsVisible: Bool) {
        let fullscreen = isFullscreenApplied
        let awake = overlayChromeFader.isAwake
        playerChrome.setVisible(fullscreen && controlsVisible, animated: true)
        overlayControl.setPresented(fullscreen && !controlsVisible && awake, animated: true)
        overlayStageView.setOverlayResizeHandleRevealed(awake, animated: true)
    }

    func commitOverlayWidth(_ width: CGFloat) {
        SettingsStore.shared.update { $0.overlayChatWidthPoints = Double(width) }
        Haptics.selection()
    }

    func toggleOverlayChatHidden() {
        setOverlayChatHidden(!overlayChatHidden)
    }

    private func setOverlayChatHidden(_ hidden: Bool) {
        guard hidden != overlayChatHidden else { return }
        overlayChatHidden = hidden
        SettingsStore.shared.update { $0.overlayChatHidden = hidden ? true : nil }
        Haptics.impact(.light)
        applyOverlayStageConfiguration(reapplyBackdrop: false)
    }

    /// The full-screen gestures as a past broadcast answers them: the same card and handle gestures as a live stream,
    /// and the picture's taps without a layout to step through, since a VOD keeps its chat in the Overlay card.
    func wireOverlayGestures() {
        let stage = overlayStageView
        stage.onOverlaySizeSnap = { size in
            SettingsStore.shared.update {
                $0.overlayChatWidth = size == .standard ? nil : size.rawValue
                $0.overlayChatWidthPoints = nil
            }
        }
        stage.onOverlayEdgeChange = { edge in
            SettingsStore.shared.update { $0.overlayChatSide = edge == .trailing ? nil : edge.rawValue }
        }
        stage.onChatHideRequest = { [weak self] in self?.setOverlayChatHidden(true) }
        stage.onChatShowRequest = { [weak self] in self?.setOverlayChatHidden(false) }
        stage.onHandleDoubleTap = { [weak self] in
            switch SettingsStore.shared.current.fullscreenGestures.handleDoubleTap {
            case .resetSize:
                SettingsStore.shared.update {
                    $0.overlayChatWidth = nil
                    $0.overlayChatWidthPoints = nil
                }
            case .hideChat:
                self?.setOverlayChatHidden(true)
            case .off:
                break
            }
        }
        stage.onCardTwoFingerTap = { [weak self] in
            switch SettingsStore.shared.current.fullscreenGestures.cardTwoFingerTap {
            case .cycleOpacity:
                let next = SettingsStore.shared.current.overlayChatBackdrop.nextPreset
                SettingsStore.shared.update { $0.overlayChatOpacity = next.stored }
            case .hideChat:
                self?.setOverlayChatHidden(true)
            case .off:
                break
            }
        }
        stage.onPictureTwoFingerTap = { [weak self] in
            guard let self, self.isFullscreenApplied else { return }
            switch SettingsStore.shared.current.fullscreenGestures.pictureTwoFingerTap {
            case .toggleChat, .nextLayout:
                self.toggleOverlayChatHidden()
            case .zoom:
                self.overlayStageView.pictureZoomed.toggle()
                Haptics.impact(.light)
                self.video.setPictureFills(self.overlayStageView.pictureZoomed)
            case .mute:
                self.video.toggleMute()
            case .off:
                break
            }
        }
        stage.onPictureZoomChange = { [weak self] zoomed in self?.video.setPictureFills(zoomed) }
        stage.onOverlayOpacityPreview = { [weak self] backdrop in
            guard let self, self.isFullscreenApplied else { return }
            self.glassBackdrop = OverlayChatCardStyle.restyle(self.chatContainer, replacing: self.glassBackdrop, with: backdrop)
        }
        stage.onOverlayOpacityChange = { backdrop in
            SettingsStore.shared.update { $0.overlayChatOpacity = backdrop.stored }
        }
        stage.handleMenuElements = { [weak self] in self?.overlayControl.menuElements?() ?? [] }
    }

    func applyOverlayChange(_ change: (inout Settings) -> Void) {
        SettingsStore.shared.update(change)
        Haptics.selection()
    }
}

#if DEBUG
extension VODViewController {
    /// Poses the VOD's Overlay choices (`-screenshotOverlayOpacity`, `-screenshotOverlaySide`,
    /// `-screenshotOverlayWidth`, `-screenshotOverlayWidthPoints`), its full screen (`-screenshotVODFull 1`) and the
    /// player's controls (`-screenshotVODControls 1`) for a capture.
    func poseVODForScreenshot() {
        if ScreenshotRouter.option("VODFull") == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.video.toggleFullscreen() }
        }
        let opacity = ScreenshotRouter.option("OverlayOpacity").flatMap(Double.init).flatMap(OverlayChatBackdrop.init(rawValue:))
        let edge = ScreenshotRouter.option("OverlaySide").flatMap(OverlayChatEdge.init(rawValue:))
        let size = ScreenshotRouter.option("OverlayWidth").flatMap(OverlayChatSize.init(rawValue:))
        let points = ScreenshotRouter.option("OverlayWidthPoints").flatMap(Double.init)
        let showsControls = ScreenshotRouter.option("VODControls") == "1"
        guard opacity != nil || edge != nil || size != nil || points != nil || showsControls else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { [weak self] in
            guard let self else { return }
            SettingsStore.shared.update { settings in
                if let opacity { settings.overlayChatOpacity = opacity == .glass ? nil : opacity.rawValue }
                if let edge { settings.overlayChatSide = edge == .trailing ? nil : edge.rawValue }
                if let size {
                    settings.overlayChatWidth = size == .standard ? nil : size.rawValue
                    settings.overlayChatWidthPoints = nil
                }
                if let points { settings.overlayChatWidthPoints = points }
            }
            if showsControls { self.video.overlay.showControls(thenHide: false) }
        }
    }
}
#endif
