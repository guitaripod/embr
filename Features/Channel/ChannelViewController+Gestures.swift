import UIKit
import EmbrCore
import MidgarCore

/// What the full-screen gestures do on a live stream's page: each one set in Settings › Full Screen › Gestures, and
/// each one saying what it did in the notice at the top when the screen itself does not show it.
extension ChannelViewController {
    var fullscreenGestures: FullscreenGestures {
        store.current.fullscreenGestures
    }

    func wireFullscreenGestures() {
        let stage = fullscreenStageView
        stage.onOverlaySizeSnap = { [weak self] size in
            self?.noteGesture("overlay width snapped to \(size.rawValue)")
            self?.updateOverlaySetup {
                $0.overlayChatWidth = size == .standard ? nil : size.rawValue
                $0.overlayChatWidthPoints = nil
            }
        }
        stage.onOverlayEdgeChange = { [weak self] edge in
            self?.noteGesture("overlay moved to the \(edge.rawValue) edge")
            self?.updateOverlaySetup { $0.overlayChatSide = edge == .trailing ? nil : edge.rawValue }
        }
        stage.onChatHideRequest = { [weak self] in
            self?.noteGesture("chat put away by a pull or a throw")
            self?.setFullscreenChatChatHidden(true)
        }
        stage.onChatShowRequest = { [weak self] in
            self?.noteGesture("chat brought back by an edge swipe")
            self?.setFullscreenChatChatHidden(false)
        }
        stage.onHandleDoubleTap = { [weak self] in self?.performHandleGesture() }
        stage.onCardTwoFingerTap = { [weak self] in self?.performCardGesture() }
        stage.onPictureTwoFingerTap = { [weak self] in
            guard let self else { return }
            self.performPictureGesture(self.fullscreenGestures.pictureTwoFingerTap)
        }
        stage.onPictureZoomChange = { [weak self] zoomed in
            self?.noteGesture("pinch \(zoomed ? "filled" : "fitted") the picture")
            self?.applyPictureZoom(zoomed, announce: true)
        }
        stage.onLayoutSwipe = { [weak self] step in
            self?.noteGesture("two-finger swipe stepped layouts by \(step)")
            self?.swipeFullscreenChatLayout(by: step)
        }
        stage.onOverlayWidthChange = { [weak self] width in
            self?.noteGesture("overlay width set to \(Int(width)) pt")
            self?.commitOverlayChatWidth(width)
        }
        stage.onOverlayOpacityPreview = { [weak self] backdrop in self?.previewOverlayBackdrop(backdrop) }
        stage.onOverlayOpacityChange = { [weak self] backdrop in
            self?.noteGesture("handle drag set overlay opacity to \(backdrop.title)")
            self?.commitOverlayBackdrop(backdrop)
        }
        stage.handleMenuElements = { [weak self] in self?.overlayChatMenuElements ?? [] }
        stage.gestures = fullscreenGestures
        bandDivider.addGestureRecognizer(dividerDoubleTap(#selector(resetChatBand)))
        fullscreenPageDivider.addGestureRecognizer(dividerDoubleTap(#selector(resetFullscreenChatWidth)))
    }

    /// Shows the Overlay card in a backdrop a drag on its handle has reached, swapping only the backdrop.
    private func previewOverlayBackdrop(_ backdrop: OverlayChatBackdrop) {
        guard fullscreenChatStage?.layout == .glass else { return }
        glassBackdrop = OverlayChatCardStyle.restyle(fullscreenStageView.chatPane, replacing: glassBackdrop, with: backdrop)
        fullscreenNotice.show(String(localized: "Overlay Opacity: \(backdrop.title)"), for: 1.8)
    }

    private func dividerDoubleTap(_ action: Selector) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer(target: self, action: action)
        recognizer.numberOfTapsRequired = 2
        return recognizer
    }

    /// Says in the log what a gesture did, so a run on a device can be read back without watching it.
    private func noteGesture(_ what: String) {
        MidgarLog.info("Full-screen gesture: \(what)", category: .ui)
    }

    /// Runs what the picture's double tap or two-finger tap is set to.
    func performPictureGesture(_ action: PictureGestureAction) {
        guard isVideoFullscreen else { return }
        noteGesture("picture tap ran \(action.rawValue)")
        switch action {
        case .toggleChat:
            toggleFullscreenChat()
        case .nextLayout:
            swipeFullscreenChatLayout(by: 1)
        case .zoom:
            fullscreenStageView.pictureZoomed.toggle()
            Haptics.impact(.light)
            applyPictureZoom(fullscreenStageView.pictureZoomed, announce: true)
        case .mute:
            guard let video = videoController else { return }
            video.toggleMute()
            fullscreenNotice.show(video.isMuted ? String(localized: "Sound Off") : String(localized: "Sound On"), for: 1.8)
        case .off:
            break
        }
    }

    /// Steps the layouts forward or back as a two-finger swipe across the picture asks, naming the one it lands on.
    func swipeFullscreenChatLayout(by step: Int) {
        guard isVideoFullscreen else { return }
        let target = fullscreenChatHidden ? chosenFullscreenChatLayout : chosenFullscreenChatLayout.stepped(by: step)
        if fullscreenChatHidden {
            setFullscreenChatChatHidden(false)
        } else {
            setFullscreenChatLayout(target)
        }
        fullscreenNotice.show(target.title, for: 1.8)
    }

    /// Fills the window with the picture or fits it again, and keeps the floating picture of Chat First whole.
    func applyPictureZoom(_ zoomed: Bool, announce: Bool) {
        let fills = zoomed && fullscreenChatStage?.layout != .focus && isVideoFullscreen
        videoController?.setPictureFills(fills)
        guard announce else { return }
        fullscreenNotice.show(zoomed ? String(localized: "Zoomed to Fill") : String(localized: "Fit to Screen"), for: 1.8)
    }

    private func performHandleGesture() {
        noteGesture("handle double tap ran \(fullscreenGestures.handleDoubleTap.rawValue)")
        switch fullscreenGestures.handleDoubleTap {
        case .resetSize:
            updateOverlaySetup {
                $0.overlayChatWidth = nil
                $0.overlayChatWidthPoints = nil
            }
            fullscreenNotice.show(String(localized: "Standard Width"), for: 1.8)
        case .hideChat:
            setFullscreenChatChatHidden(true)
        case .off:
            break
        }
    }

    private func performCardGesture() {
        noteGesture("card two-finger tap ran \(fullscreenGestures.cardTwoFingerTap.rawValue)")
        switch fullscreenGestures.cardTwoFingerTap {
        case .cycleOpacity:
            let next = fullscreenSettings.overlayChatBackdrop.nextPreset
            updateOverlaySetup { $0.overlayChatOpacity = next.stored }
            fullscreenNotice.show(String(localized: "Overlay Opacity: \(next.title)"), for: 1.8)
        case .hideChat:
            setFullscreenChatChatHidden(true)
        case .off:
            break
        }
    }

    /// The handles' double tap: the band and the column go back to the size they had before the viewer dragged them.
    @objc func resetChatBand() {
        guard fullscreenGestures.handleDoubleTap != .off else { return }
        guard fullscreenGestures.handleDoubleTap == .resetSize else {
            setFullscreenChatChatHidden(true)
            return
        }
        Haptics.impact(.light)
        chatBandHeight = 0
        UserDefaults.standard.removeObject(forKey: Self.chatBandHeightKey)
        animateStage { self.fullscreenStageView.band = FullscreenChatLayout.bandHeight(for: self.view.bounds.height) }
    }

    @objc func resetFullscreenChatWidth() {
        guard fullscreenGestures.handleDoubleTap != .off else { return }
        guard fullscreenGestures.handleDoubleTap == .resetSize else {
            setFullscreenChatChatHidden(true)
            return
        }
        Haptics.impact(.light)
        chatColumnWidth = 0
        UserDefaults.standard.removeObject(forKey: Self.chatColumnWidthKey)
        animateStage {
            self.fullscreenStageView.chatWidth = FullscreenChatLayout.columnWidth(0, windowWidth: self.view.bounds.width)
        }
    }

    private func animateStage(_ change: @escaping () -> Void) {
        guard !Motion.reduced, view.window != nil else {
            change()
            return
        }
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4, options: [.allowUserInteraction]) {
            change()
            self.fullscreenStageView.layoutIfNeeded()
        }
    }

    /// A pull on the band's or the column's seam past its smallest size: the overshoot a finger has made, and whether
    /// letting go now would put chat away.
    func dividerOvershoot(proposed: CGFloat, smallest: CGFloat) -> (shown: CGFloat, overshoot: CGFloat, armed: Bool) {
        guard fullscreenGestures.handleDragToHide, proposed < smallest else { return (proposed, 0, false) }
        let overshoot = smallest - proposed
        let armed = FullscreenGestureMath.dragHides(overshoot: Double(overshoot), velocityTowardEdge: 0, enabled: true)
        return (smallest - CGFloat(FullscreenGestureMath.rubberBand(Double(overshoot))), overshoot, armed)
    }
}
