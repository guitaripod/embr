import UIKit
import EmbrCore

/// A resize of the Overlay card under way: the width it shows, how far a pull has gone past its smallest, and the
/// preset it has settled on.
nonisolated struct OverlayResize: Sendable {
    var shownWidth: CGFloat?
    var overshoot: CGFloat = 0
    var snapped: Int?
    var armed = false
}

/// The full-screen stage's gestures, set in Settings › Full Screen › Gestures: pinch and two-finger taps on the picture,
/// a two-finger swipe across it between layouts, pinching, carrying and throwing the Overlay card, snapping its handle to
/// the preset widths, pulling it past its smallest to put chat away, and a swipe in from the edge to bring chat back.
extension FullscreenChatStageView {
    static func tap(_ target: Any, _ action: Selector, taps: Int, touches: Int) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer(target: target, action: action)
        recognizer.numberOfTapsRequired = taps
        recognizer.numberOfTouchesRequired = touches
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        return recognizer
    }

    static func twoFingerPan(_ target: Any, _ action: Selector) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer(target: target, action: action)
        recognizer.minimumNumberOfTouches = 2
        recognizer.maximumNumberOfTouches = 2
        recognizer.cancelsTouchesInView = false
        return recognizer
    }

    func installGestures() {
        overlayResizeHandle.addGestureRecognizer(handleDoubleTap)
        overlayResizeHandle.addInteraction(UIContextMenuInteraction(delegate: self))
        chatPane.addGestureRecognizer(cardPinch)
        chatPane.addGestureRecognizer(cardPan)
        chatPane.addGestureRecognizer(cardTwoFingerTap)
        addGestureRecognizer(picturePinch)
        videoPane.addGestureRecognizer(pictureSwipe)
        videoPane.addGestureRecognizer(pictureTwoFingerTap)
        addGestureRecognizer(edgeSwipe)
        pictureTwoFingerTap.require(toFail: picturePinch)
        cardTwoFingerTap.require(toFail: cardPinch)
        for recognizer in [handleDoubleTap, cardPinch, cardPan, cardTwoFingerTap, picturePinch, pictureSwipe, pictureTwoFingerTap, edgeSwipe] as [UIGestureRecognizer] {
            recognizer.delegate = self
        }
        updateGestureAvailability()
    }

    /// Turns each recognizer on only where its gesture means something: the card's own while the Overlay card shows,
    /// the edge swipe while chat is hidden, and every one the viewer has turned off stays off.
    func updateGestureAvailability() {
        let card = layout == .glass && !hidesChat
        setEnabled(cardPinch, card && !docksCard && gestures.cardPinch)
        setEnabled(cardPan, card && !docksCard && gestures.cardMove)
        setEnabled(cardTwoFingerTap, card && gestures.cardTwoFingerTap != .off)
        setEnabled(handleDoubleTap, gestures.handleDoubleTap != .off)
        setEnabled(picturePinch, gestures.pinchToZoom && layout != .focus)
        setEnabled(pictureSwipe, gestures.swipeBetweenLayouts && onLayoutSwipe != nil)
        setEnabled(pictureTwoFingerTap, gestures.pictureTwoFingerTap != .off)
        setEnabled(edgeSwipe, gestures.edgeSwipe && hidesChat)
        let edge: UIRectEdge = layout == .glass && overlayEdge == .leading ? .left : .right
        if edgeSwipe.edges != edge { edgeSwipe.edges = edge }
    }

    private func setEnabled(_ recognizer: UIGestureRecognizer, _ enabled: Bool) {
        if recognizer.isEnabled != enabled { recognizer.isEnabled = enabled }
    }

    /// Sets a pane's place by its bounds and centre, so a card carried by a transform keeps it while the stage lays out.
    func place(_ pane: UIView, in frame: CGRect) {
        pane.bounds = CGRect(origin: .zero, size: frame.size)
        pane.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// The card's three preset widths at this window's size.
    private var overlayDetents: [Double] {
        let area = bounds.inset(by: safeAreaInsets)
        return OverlayChatSize.allCases.map { Double(clampedOverlayWidth(chatWidth * CGFloat($0.scale), in: area)) }
    }

    func beginOverlayResize() {
        let area = bounds.inset(by: safeAreaInsets)
        overlayDragStartWidth = resolvedOverlayWidth(in: area)
        resize = OverlayResize(shownWidth: overlayDragStartWidth)
        overlayResizeHandle.setDragging(true)
        Haptics.prepareImpact()
    }

    /// Shows the card at the width a finger asks for: settled on a preset within reach of one, or past its smallest
    /// on a rubber band that warns, with a firmer tap, once letting go would put chat away.
    func proposeOverlayWidth(_ proposed: CGFloat) {
        let area = bounds.inset(by: safeAreaInsets)
        let smallest = clampedOverlayWidth(0, in: area)
        let overshoot = gestures.handleDragToHide ? max(0, smallest - proposed) : 0
        var next = OverlayResize(overshoot: overshoot)
        if overshoot > 0 {
            next.shownWidth = smallest - CGFloat(FullscreenGestureMath.rubberBand(Double(overshoot)))
        } else {
            let settled = FullscreenGestureMath.snap(Double(clampedOverlayWidth(proposed, in: area)), to: overlayDetents, enabled: gestures.handleSnaps)
            next.shownWidth = clampedOverlayWidth(CGFloat(settled.width), in: area)
            next.snapped = settled.snapped
        }
        next.armed = FullscreenGestureMath.dragHides(overshoot: Double(overshoot), velocityTowardEdge: 0, enabled: gestures.handleDragToHide)
        if let snapped = next.snapped, snapped != resize.snapped {
            Haptics.selection()
            overlayResizeHandle.pulse()
        }
        if next.armed != resize.armed {
            Haptics.impact(next.armed ? .medium : .light)
            overlayResizeHandle.setArmed(next.armed)
        }
        resize = next
        chatPane.alpha = next.armed ? 0.4 : 1 - min(0.35, overshoot / CGFloat(FullscreenGestureMath.hideOvershoot) * 0.35)
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// Lets go of a resize: puts chat away when the pull went far enough, keeps the preset it settled on, or keeps the
    /// width the finger left.
    func endOverlayResize(velocityTowardEdge: CGFloat, cancelled: Bool) {
        overlayResizeHandle.setDragging(false)
        let finished = resize
        resize = OverlayResize()
        let area = bounds.inset(by: safeAreaInsets)
        if !cancelled, FullscreenGestureMath.dragHides(
            overshoot: Double(finished.overshoot),
            velocityTowardEdge: Double(velocityTowardEdge),
            enabled: gestures.handleDragToHide
        ) {
            setNeedsLayout()
            layoutIfNeeded()
            throwCardOff()
            return
        }
        if !cancelled {
            if let index = finished.snapped, OverlayChatSize.allCases.indices.contains(index) {
                let size = OverlayChatSize.allCases[index]
                overlayScale = size.scale
                overlayWidth = 0
                onOverlaySizeSnap?(size)
            } else {
                let committed = clampedOverlayWidth(finished.shownWidth ?? overlayDragStartWidth, in: area)
                overlayWidth = committed
                onOverlayWidthChange?(committed)
            }
        }
        settle {
            self.chatPane.alpha = 1
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    /// Sends the card off its own edge of the window, then asks the owner to hide chat.
    func beginOpacityDrag() {
        opacityDrag = (overlayBackdrop, overlayBackdrop)
        overlayResizeHandle.setDragging(true)
    }

    /// Moves the card's backdrop to the 10 % step the finger has reached, with a tick and a swell of the grip on each.
    func proposeOpacity(dragUp: CGFloat) {
        guard let drag = opacityDrag else { return }
        let level = FullscreenGestureMath.opacity(from: drag.start.rawValue, dragUp: Double(dragUp))
        guard let next = OverlayChatBackdrop(rawValue: level), next != drag.shown else { return }
        opacityDrag = (drag.start, next)
        Haptics.selection()
        overlayResizeHandle.pulse()
        onOverlayOpacityPreview?(next)
    }

    func endOpacityDrag(cancelled: Bool) {
        guard let drag = opacityDrag else { return }
        opacityDrag = nil
        overlayResizeHandle.setDragging(false)
        guard drag.shown != drag.start else { return }
        if cancelled {
            onOverlayOpacityPreview?(drag.start)
        } else {
            overlayBackdrop = drag.shown
            onOverlayOpacityChange?(drag.shown)
        }
    }

    func throwCardOff() {
        Haptics.impact(.medium)
        let leading = overlayEdge == .leading
        let frame = chatPane.frame
        let distance = leading ? -(frame.maxX + 24) : bounds.width - frame.minX + 24
        let finish = {
            self.onChatHideRequest?()
            self.chatPane.transform = .identity
            self.overlayResizeHandle.transform = .identity
            self.chatPane.alpha = 1
            self.overlayResizeHandle.alpha = 1
            self.setNeedsLayout()
        }
        guard !Motion.reduced, window != nil else {
            finish()
            return
        }
        UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
            let move = CGAffineTransform(translationX: distance, y: 0)
            self.chatPane.transform = move
            self.overlayResizeHandle.transform = move
            self.chatPane.alpha = 0.6
            self.overlayResizeHandle.alpha = 0
        } completion: { _ in finish() }
    }

    private func settle(_ changes: @escaping () -> Void) {
        guard !Motion.reduced, window != nil else {
            changes()
            return
        }
        UIView.animate(
            withDuration: 0.42,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.4,
            options: [.beginFromCurrentState, .allowUserInteraction],
            animations: changes
        )
    }

    @objc func handleHandleDoubleTap() {
        onOverlayResizeActivity?()
        Haptics.impact(.light)
        onHandleDoubleTap?()
    }

    @objc func handleCardPinch(_ recognizer: UIPinchGestureRecognizer) {
        onOverlayResizeActivity?()
        switch recognizer.state {
        case .began:
            cancelDisplacedRecognizers()
            beginOverlayResize()
        case .changed:
            proposeOverlayWidth(overlayDragStartWidth * recognizer.scale)
        default:
            displacedRecognizers.removeAll()
            endOverlayResize(velocityTowardEdge: -recognizer.velocity * 400, cancelled: recognizer.state == .cancelled)
        }
    }

    /// Two fingers carry the card across the picture: it lands on the side of the window it is let go over, or leaves
    /// through its own edge when flung that way, putting chat away.
    @objc func handleCardPan(_ recognizer: UIPanGestureRecognizer) {
        onOverlayResizeActivity?()
        let shift = recognizer.translation(in: self).x
        switch recognizer.state {
        case .began:
            cancelDisplacedRecognizers()
            Haptics.impact(.light)
            UIView.animate(withDuration: 0.15) { self.overlayResizeHandle.alpha = 0 }
            carryCard(by: shift)
        case .changed:
            carryCard(by: shift)
        case .ended:
            displacedRecognizers.removeAll()
            dropCard(velocityX: recognizer.velocity(in: self).x)
        default:
            displacedRecognizers.removeAll()
            settle {
                self.chatPane.transform = .identity
                self.overlayResizeHandle.transform = .identity
                self.overlayResizeHandle.alpha = 1
            }
        }
    }

    private func carryCard(by shift: CGFloat) {
        let lift = Motion.reduced ? CGAffineTransform.identity : CGAffineTransform(scaleX: 1.02, y: 1.02)
        chatPane.transform = lift.concatenating(CGAffineTransform(translationX: shift, y: 0))
        overlayResizeHandle.transform = CGAffineTransform(translationX: shift, y: 0)
    }

    private func dropCard(velocityX: CGFloat) {
        let frame = chatPane.frame
        let leading = overlayEdge == .leading
        if gestures.handleDragToHide, FullscreenGestureMath.throwsOffEdge(
            cardMinX: Double(frame.minX),
            cardWidth: Double(frame.width),
            velocityX: Double(velocityX),
            containerWidth: Double(bounds.width),
            leading: leading
        ) {
            throwCardOff()
            return
        }
        let landsLeading = FullscreenGestureMath.endsOnLeadingSide(
            centerX: Double(frame.midX),
            velocityX: Double(velocityX),
            containerWidth: Double(bounds.width)
        )
        let edge: OverlayChatEdge = landsLeading ? .leading : .trailing
        let shownCenter = chatPane.center.x + chatPane.transform.tx
        let changed = edge != overlayEdge
        overlayEdge = edge
        layoutIfNeeded()
        chatPane.transform = CGAffineTransform(translationX: shownCenter - chatPane.center.x, y: 0)
        overlayResizeHandle.transform = .identity
        if changed {
            Haptics.selection()
            onOverlayEdgeChange?(edge)
        }
        settle {
            self.chatPane.transform = .identity
            self.overlayResizeHandle.alpha = 1
        }
    }

    @objc func handleCardTwoFingerTap() {
        onOverlayResizeActivity?()
        Haptics.impact(.light)
        onCardTwoFingerTap?()
    }

    @objc func handlePictureTwoFingerTap() {
        onOverlayResizeActivity?()
        onPictureTwoFingerTap?()
    }

    /// A pinch out past its threshold fills the window with the picture and a pinch in fits it again, the moment the
    /// fingers cross it, as the TV app does.
    @objc func handlePicturePinch(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pictureGestureZoomed = pictureZoomed
        case .changed:
            let next = FullscreenGestureMath.zoom(afterPinchScale: Double(recognizer.scale), wasZoomed: pictureGestureZoomed)
            guard next != pictureZoomed else { return }
            pictureZoomed = next
            Haptics.impact(.light)
            onPictureZoomChange?(next)
        default:
            break
        }
    }

    @objc func handlePictureSwipe(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pictureGestureZoomed = pictureZoomed
        case .ended:
            guard pictureZoomed == pictureGestureZoomed else { return }
            let translation = recognizer.translation(in: self)
            guard let step = FullscreenGestureMath.layoutStep(
                translationX: Double(translation.x),
                translationY: Double(translation.y),
                velocityX: Double(recognizer.velocity(in: self).x)
            ) else { return }
            onLayoutSwipe?(step)
        default:
            break
        }
    }

    @objc func handleEdgeSwipe(_ recognizer: UIScreenEdgePanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            edgeSwipeFired = false
        case .changed, .ended:
            let travel = abs(recognizer.translation(in: self).x)
            let flung = recognizer.state == .ended && abs(recognizer.velocity(in: self).x) > 300
            guard !edgeSwipeFired, travel > 30 || flung else { return }
            edgeSwipeFired = true
            Haptics.impact(.light)
            onChatShowRequest?()
        default:
            break
        }
    }

    /// Stops the chat's own scroll or swipe that started alongside a two-finger gesture on the card, which has taken over.
    private func cancelDisplacedRecognizers() {
        for recognizer in displacedRecognizers where recognizer.state == .began || recognizer.state == .changed {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
        displacedRecognizers.removeAll()
    }
}

extension FullscreenChatStageView: UIGestureRecognizerDelegate {
    /// Answers both as the stage's own recognizers' delegate and as the view the edge swipe is attached to: a
    /// two-finger pan starts only when it goes more across than up and down, leaving that to the chat's scroll.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === picturePinch {
            return pinchLandsOnPicture(picturePinch)
        }
        if gestureRecognizer === cardPan || gestureRecognizer === pictureSwipe, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let velocity = pan.velocity(in: self)
            return abs(velocity.x) > abs(velocity.y)
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// A pinch belongs to the picture when the point between the fingers is on it and not on the chat, so fingers that
    /// straddle the card's edge still zoom the picture they are mostly over.
    private func pinchLandsOnPicture(_ pinch: UIPinchGestureRecognizer) -> Bool {
        let point = pinch.location(in: self)
        let onChat = !chatPane.isHidden && chatPane.alpha > 0.01 && chatPane.frame.contains(point)
        return videoPane.frame.contains(point) && !onChat
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === pictureTwoFingerTap || gestureRecognizer === cardTwoFingerTap {
            return !touch.isOnControl
        }
        return true
    }

    /// Two fingers on the card seldom land on one message, and each message hears a tap of its own then, so the card's
    /// tap goes along with theirs; the chat keeps them from answering it.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        let pair = Set([ObjectIdentifier(gestureRecognizer), ObjectIdentifier(other)])
        if pair == Set([ObjectIdentifier(picturePinch), ObjectIdentifier(pictureSwipe)]) { return true }
        if gestureRecognizer === cardPan || gestureRecognizer === cardPinch {
            guard other !== cardPan, other !== cardPinch, let view = other.view, view.isDescendant(of: chatPane) else { return false }
            displacedRecognizers.append(other)
            return true
        }
        if gestureRecognizer === cardTwoFingerTap {
            return other !== cardPan && other !== cardPinch && other.view?.isDescendant(of: chatPane) == true
        }
        if gestureRecognizer === picturePinch || gestureRecognizer === pictureSwipe {
            return other.view?.isDescendant(of: videoPane) == true || other === picturePinch || other === pictureSwipe
        }
        return false
    }
}

extension FullscreenChatStageView: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard layout == .glass, let elements = handleMenuElements?(), !elements.isEmpty else { return nil }
        onOverlayResizeActivity?()
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: elements)
        }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configuration: UIContextMenuConfiguration,
        highlightPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        handlePreview()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        handlePreview()
    }

    /// The handle lifts as a capsule around its grip rather than as the whole hairline.
    private func handlePreview() -> UITargetedPreview {
        let handle = overlayResizeHandle
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        let grip = CGRect(x: 0, y: (handle.bounds.height - 64) / 2, width: handle.bounds.width, height: 64)
        parameters.visiblePath = UIBezierPath(roundedRect: grip, cornerRadius: handle.bounds.width / 2)
        return UITargetedPreview(view: handle, parameters: parameters)
    }
}
