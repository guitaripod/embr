import UIKit
import EmbrCore

/// The full-screen stage: the picture and the chat are placed by arithmetic rather than by a stack,
/// since every layout is a plain division of one rectangle and the chat measures itself from the
/// frame it is given. The view spans the window; the two panes are its only children.
@MainActor
final class FullscreenChatStageView: UIView {
    let videoPane = UIView()
    let chatPane = UIView()
    /// Black behind the picture where it keeps clear of the camera at the side, of the home indicator or of the crease.
    private let pictureGround = UIView()

    var layout: FullscreenChatLayout = .glass { didSet { setNeedsLayout() } }
    var band: CGFloat = 0 { didSet { setNeedsLayout() } }
    var chatWidth: CGFloat = 0 { didSet { setNeedsLayout() } }
    var fold: FoldRegion? { didSet { setNeedsLayout() } }
    var hidesChat = false { didSet { setNeedsLayout() } }
    var overlayEdge: OverlayChatEdge = .trailing { didSet { setNeedsLayout() } }
    var overlayScale: CGFloat = 1 { didSet { setNeedsLayout() } }
    /// The Overlay card's width in points once the viewer has dragged it; zero keeps the preset scale.
    var overlayWidth: CGFloat = 0 { didSet { if overlayWidth != oldValue { setNeedsLayout() } } }
    var onOverlayWidthChange: ((CGFloat) -> Void)?
    /// Called on every step of a drag on the Overlay card's handle, so the chrome stays awake while it is in use.
    var onOverlayResizeActivity: (() -> Void)?
    /// Which gestures the stage answers; the owner sets it from Settings › Full Screen › Gestures.
    var gestures: FullscreenGestures = .standard { didSet { updateGestureAvailability() } }
    /// Whether the picture fills the window, cropping its edges, instead of fitting inside it.
    var pictureZoomed = false {
        didSet {
            videoPane.accessibilityValue = pictureZoomed ? "filled" : "fitted"
            if pictureZoomed != oldValue { setNeedsLayout() }
        }
    }
    /// A drag or pinch on the Overlay card let go on one of its preset widths.
    var onOverlaySizeSnap: ((OverlayChatSize) -> Void)?
    /// The Overlay card was carried to the other side of the window.
    var onOverlayEdgeChange: ((OverlayChatEdge) -> Void)?
    /// A gesture put the chat away: a handle pulled past its smallest size, or the card thrown off its edge.
    var onChatHideRequest: (() -> Void)?
    /// A swipe in from the window's edge brought hidden chat back.
    var onChatShowRequest: (() -> Void)?
    var onHandleDoubleTap: (() -> Void)?
    var onCardTwoFingerTap: (() -> Void)?
    var onPictureTwoFingerTap: (() -> Void)?
    var onPictureZoomChange: ((Bool) -> Void)?
    /// A two-finger swipe across the picture: 1 steps to the next layout, -1 back.
    var onLayoutSwipe: ((Int) -> Void)?
    /// Told on every layout how much of the picture the Overlay card lies over, for the player's controls to stand clear.
    var onPictureCovered: ((PictureCover) -> Void)?
    /// What pressing and holding the Overlay card's handle offers.
    var handleMenuElements: (() -> [UIMenuElement])?
    /// The Overlay card's backdrop as Settings has it, where an up-and-down drag on the handle starts from.
    var overlayBackdrop: OverlayChatBackdrop = .glass
    /// Each 10 % step an up-and-down drag on the handle reaches, for the card to show at once; the drag let go of
    /// early or cancelled sends the backdrop it began with.
    var onOverlayOpacityPreview: ((OverlayChatBackdrop) -> Void)?
    /// An up-and-down drag on the handle let go of on a new backdrop.
    var onOverlayOpacityChange: ((OverlayChatBackdrop) -> Void)?

    static let inset: CGFloat = 12
    /// Room kept beside the floating picture for the layout chip, which holds the window's top-right corner.
    private static let chipClearance: CGFloat = 52
    static let minimumOverlayWidth: CGFloat = 160
    /// The least height of a folded device's lower half that a chat is worth standing on.
    private static let leastBase: CGFloat = 150

    let overlayResizeHandle = OverlayResizeHandleView()
    private lazy var overlayResizePan = UIPanGestureRecognizer(target: self, action: #selector(handleOverlayResizePan(_:)))
    lazy var handleDoubleTap = Self.tap(self, #selector(handleHandleDoubleTap), taps: 2, touches: 1)
    lazy var cardPinch = UIPinchGestureRecognizer(target: self, action: #selector(handleCardPinch(_:)))
    lazy var cardPan = Self.twoFingerPan(self, #selector(handleCardPan(_:)))
    lazy var cardTwoFingerTap = Self.tap(self, #selector(handleCardTwoFingerTap), taps: 1, touches: 2)
    lazy var picturePinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePicturePinch(_:)))
    lazy var pictureSwipe = Self.twoFingerPan(self, #selector(handlePictureSwipe(_:)))
    lazy var pictureTwoFingerTap = Self.tap(self, #selector(handlePictureTwoFingerTap), taps: 1, touches: 2)
    lazy var edgeSwipe = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgeSwipe(_:)))
    var overlayDragStartWidth: CGFloat = 0
    /// The width the card shows while a drag or pinch is under way, which may sit below its smallest under a pull to hide.
    var resize = OverlayResize()
    /// The chat's own recognizers that started alongside a two-finger gesture on the card, cancelled once it takes over.
    var displacedRecognizers: [UIGestureRecognizer] = []
    var pictureGestureZoomed = false
    /// The backdrop an up-and-down drag on the handle began from and the one it shows now; nil while none is under way.
    var opacityDrag: (start: OverlayChatBackdrop, shown: OverlayChatBackdrop)?
    var edgeSwipeFired = false

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        videoPane.backgroundColor = .black
        videoPane.clipsToBounds = true
        videoPane.accessibilityIdentifier = "fullscreen.picture"
        chatPane.accessibilityIdentifier = "fullscreen.chatcard"
        chatPane.backgroundColor = .clear
        pictureGround.backgroundColor = .black
        pictureGround.isUserInteractionEnabled = false
        addSubview(pictureGround)
        addSubview(videoPane)
        addSubview(chatPane)
        overlayResizeHandle.isHidden = true
        overlayResizeHandle.addGestureRecognizer(overlayResizePan)
        overlayResizeHandle.onAccessibilityAdjust = { [weak self] delta in self?.adjustOverlayWidth(by: delta) }
        addSubview(overlayResizeHandle)
        installGestures()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: safeAreaInsets)
        var video = pictureRoom, ground = video == bounds ? .zero : bounds
        var chat = CGRect.zero
        switch layout {
        case .glass:
            chat = base.map { dockedCard(on: $0, in: area) } ?? floatingCard(in: area)
        case .page:
            if bounds.width > bounds.height {
                var width = atMost(chatWidth, area.width - 280)
                if case .vertical(_, let maxX)? = fold, area.maxX - maxX >= 240 { width = area.maxX - maxX }
                let seam = (area.maxX - width).rounded(), room = bounds.maxY - area.minY
                if width > 0 { chat = CGRect(x: seam, y: area.minY, width: bounds.maxX - seam, height: room) }
                let clearsCamera = VerticalBar.isPresent(in: traitCollection) && !pictureZoomed && Self.clearsCamera(in: bounds, area: area, seam: seam)
                let start = clearsCamera ? bounds.minX : area.minX
                video = CGRect(x: start, y: area.minY, width: max(0, seam - start), height: area.height)
                ground = CGRect(x: bounds.minX, y: area.minY, width: seam - bounds.minX, height: room)
            } else {
                ground = .zero
                let height = min(area.height, area.width * 9 / 16).rounded(.down)
                video = CGRect(x: area.minX, y: area.minY, width: area.width, height: height)
                var top = video.maxY
                if let base, pictureRoom.maxY >= top {
                    video.size.height = pictureRoom.maxY - area.minY
                    top = base.minY
                }
                chat = CGRect(x: area.minX, y: top, width: area.width, height: max(0, bounds.maxY - top))
            }
        case .band:
            let height = atMost(band, area.height - 120)
            var picture = max(0, (area.maxY - height).rounded(.down))
            var chatTop = picture
            if let base {
                chatTop = base.minY
                picture = pictureRoom.maxY
            }
            video = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: picture)
            chat = CGRect(x: bounds.minX, y: chatTop, width: bounds.width, height: max(0, bounds.maxY - chatTop))
        case .focus:
            ground = .zero
            chat = bounds
            let width = atMost(Self.focusCardWidth(in: bounds.size, area: area), area.width - 2 * Self.inset).rounded(.down)
            video = CGRect(
                x: max(area.minX + Self.inset, area.maxX - Self.inset - Self.chipClearance - width),
                y: area.minY + Self.inset,
                width: width,
                height: (width * 9 / 16).rounded(.down)
            )
        case .ticker:
            break
        }
        if hidesChat {
            chat = .zero
            video = pictureRoom
            ground = video == bounds ? .zero : bounds
        }
        pictureGround.frame = ground.integral
        videoPane.frame = video.integral
        place(chatPane, in: chat.isEmpty ? unseenChat : chat.integral)
        videoPane.isHidden = video.isEmpty
        chatPane.isHidden = chat.isEmpty
        layoutOverlayResizeHandle(in: chat.integral)
        onPictureCovered?(pictureCover(by: chat.integral))
    }

    /// Where the chat stands while nobody sees it: where it was, or over the whole stage before it had a place. In a list
    /// without a size UIKit leaves the messages that arrive out of the layout, and ends the app over the first of them as
    /// the chat comes back.
    private var unseenChat: CGRect {
        chatPane.bounds.isEmpty ? bounds : chatPane.frame
    }

    /// The half of a device folded like a laptop that lies on the table, where it is tall enough for a chat.
    private var base: CGRect? {
        guard case .horizontal(_, let maxY)? = fold, bounds.maxY - maxY >= Self.leastBase else { return nil }
        return CGRect(x: bounds.minX, y: maxY, width: bounds.width, height: bounds.maxY - maxY)
    }

    /// Whether the Overlay card lies on that half, where it takes all of it and has no width or side to choose.
    var docksCard: Bool { layout == .glass && base != nil }

    /// What a picture with the stage to itself takes: all of it, or the half that stands upright on a device folded like a
    /// laptop, since a picture across the crease is bent in the middle.
    private var pictureRoom: CGRect {
        guard base != nil, case .horizontal(let minY, _)? = fold else { return bounds }
        return CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, minY - bounds.minY))
    }

    private func dockedCard(on base: CGRect, in area: CGRect) -> CGRect {
        CGRect(x: area.minX + Self.inset, y: base.minY, width: max(0, area.width - 2 * Self.inset), height: max(0, area.maxY - Self.inset - base.minY))
    }

    private func floatingCard(in area: CGRect) -> CGRect {
        let width = resolvedOverlayWidth(in: area).rounded(.down)
        return CGRect(
            x: overlayEdge == .leading ? (area.minX + Self.inset).rounded(.up) : (area.maxX - Self.inset - width).rounded(.down),
            y: area.minY + Self.inset,
            width: width,
            height: max(0, area.height - 2 * Self.inset)
        )
    }

    /// Whether a picture beside the chat may start at the window's edge on a closed iPhone Duo held sideways. The camera is in
    /// a corner there rather than halfway down, and a picture of the usual shape passes between the two corners.
    static func clearsCamera(in bounds: CGRect, area: CGRect, seam: CGFloat) -> Bool {
        let width = seam - bounds.minX, height = min(width * 9 / 16, area.height)
        return VerticalBar.passesCorners(CGRect(x: bounds.minX, y: area.midY - height / 2, width: width, height: height), of: bounds)
    }

    private func pictureCover(by card: CGRect) -> PictureCover {
        guard layout == .glass, !docksCard, !card.isEmpty else { return PictureCover() }
        let area = bounds.inset(by: safeAreaInsets)
        return overlayEdge == .leading
            ? PictureCover(left: max(0, card.maxX - videoPane.frame.minX), free: area.maxX - card.maxX)
            : PictureCover(right: max(0, videoPane.frame.maxX - card.minX), free: card.minX - area.minX)
    }

    /// Fades the Overlay card's handle in or out of sight. It keeps catching a finger while faded, so the card's edge
    /// can be dragged straight away; the touch wakes it.
    func setOverlayResizeHandleRevealed(_ revealed: Bool, animated: Bool) {
        overlayResizeHandle.setRevealed(revealed, animated: animated)
    }

    private func layoutOverlayResizeHandle(in chat: CGRect) {
        let shows = layout == .glass && !docksCard && !hidesChat && !chat.isEmpty
        overlayResizeHandle.isHidden = !shows
        updateGestureAvailability()
        guard shows else { return }
        let edgeX = overlayEdge == .leading ? chat.maxX : chat.minX
        place(overlayResizeHandle, in: CGRect(
            x: edgeX - OverlayResizeHandleView.hitWidth / 2,
            y: chat.minY,
            width: OverlayResizeHandleView.hitWidth,
            height: chat.height
        ))
        bringSubviewToFront(overlayResizeHandle)
    }

    func resolvedOverlayWidth(in area: CGRect) -> CGFloat {
        let available = area.width - 2 * Self.inset
        if let shown = resize.shownWidth { return max(0, min(shown, available)) }
        let width = overlayWidth > 0 ? overlayWidth : chatWidth * overlayScale
        return max(0, min(width, available))
    }

    func clampedOverlayWidth(_ proposed: CGFloat, in area: CGRect) -> CGFloat {
        let available = max(Self.minimumOverlayWidth, area.width - 2 * Self.inset)
        let minimum = min(Self.minimumOverlayWidth, available)
        return min(available, max(minimum, proposed))
    }

    @objc private func handleOverlayResizePan(_ recognizer: UIPanGestureRecognizer) {
        onOverlayResizeActivity?()
        let moved = recognizer.translation(in: self)
        let translation = moved.x
        switch recognizer.state {
        case .began:
            if gestures.handleOpacityDrag, Self.runsUpOrDown(moved, velocity: recognizer.velocity(in: self)) {
                beginOpacityDrag()
            } else {
                beginOverlayResize()
            }
        case .changed:
            if opacityDrag != nil {
                proposeOpacity(dragUp: -moved.y)
            } else {
                proposeOverlayWidth(overlayEdge == .trailing ? overlayDragStartWidth - translation : overlayDragStartWidth + translation)
            }
        default:
            if opacityDrag != nil {
                endOpacityDrag(cancelled: recognizer.state == .cancelled)
                return
            }
            let velocity = recognizer.velocity(in: self).x
            endOverlayResize(velocityTowardEdge: overlayEdge == .trailing ? velocity : -velocity, cancelled: recognizer.state == .cancelled)
        }
    }

    /// Whether a drag on the handle goes more up and down than across: by where the finger has gone, or by its velocity
    /// when the pan reports no travel yet as it begins.
    private static func runsUpOrDown(_ moved: CGPoint, velocity: CGPoint) -> Bool {
        let probe = moved == .zero ? velocity : moved
        return abs(probe.y) > abs(probe.x)
    }

    private func adjustOverlayWidth(by delta: CGFloat) {
        let area = bounds.inset(by: safeAreaInsets)
        let next = clampedOverlayWidth(resolvedOverlayWidth(in: area) + delta, in: area)
        overlayWidth = next
        setNeedsLayout()
        onOverlayWidthChange?(next)
    }

    /// The floating picture's width: up to 42 % of the window, and never taller than 40 % of the room, so a phone on
    /// its side keeps most of its chat in view under a card instead of a half-screen picture over it.
    static func focusCardWidth(in size: CGSize, area: CGRect) -> CGFloat {
        min(430, size.width * 0.42, area.height * 0.4 * 16 / 9)
    }

    private func atMost(_ value: CGFloat, _ limit: CGFloat) -> CGFloat {
        max(0, min(value, limit))
    }
}


/// The grip on the inner edge of the Overlay chat card: a hairline with a handle, wide enough to
/// catch a finger and adjustable with VoiceOver. It lays itself out by frame so the stage keeps
/// dividing its rectangle by arithmetic alone.
@MainActor
final class OverlayResizeHandleView: UIView {
    static let hitWidth: CGFloat = 16

    var onAccessibilityAdjust: ((CGFloat) -> Void)?

    private let line = UIView()
    private let grip = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isHidden = true
        line.backgroundColor = Theme.surfaceElevated
        grip.backgroundColor = Theme.secondaryText.withAlphaComponent(0.45)
        grip.layer.cornerRadius = 2.5
        grip.layer.cornerCurve = .continuous
        addSubview(line)
        addSubview(grip)
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Chat Width")
        accessibilityTraits = .adjustable
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        line.frame = CGRect(x: (bounds.width - 1) / 2, y: 0, width: 1, height: bounds.height)
        grip.frame = CGRect(x: (bounds.width - 5) / 2, y: (bounds.height - 44) / 2, width: 5, height: 44)
    }

    /// Shows or fades the hairline and grip, leaving the view itself in place to take a drag.
    func setRevealed(_ revealed: Bool, animated: Bool) {
        let target: CGFloat = revealed ? 1 : 0
        guard line.alpha != target || grip.alpha != target else { return }
        let changes = {
            self.line.alpha = target
            self.grip.alpha = target
        }
        guard animated, !Motion.reduced, window != nil else {
            changes()
            return
        }
        UIView.animate(
            withDuration: revealed ? 0.18 : 0.35,
            delay: 0,
            options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction],
            animations: changes
        )
    }

    func setDragging(_ dragging: Bool) {
        isDragging = dragging
        if !dragging { isArmed = false }
        UIView.animate(withDuration: 0.15) {
            self.applyGripLook()
        }
    }

    /// Marks a pull far enough past the smallest width that letting go hides the chat.
    func setArmed(_ armed: Bool) {
        guard armed != isArmed else { return }
        isArmed = armed
        UIView.animate(withDuration: 0.15) {
            self.applyGripLook()
        }
    }

    /// A short swell of the grip as a drag settles on one of the card's preset widths.
    func pulse() {
        guard !Motion.reduced else { return }
        UIView.animate(withDuration: 0.09, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.grip.transform = CGAffineTransform(scaleX: 2, y: 1.45)
        } completion: { _ in
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.applyGripLook()
            }
        }
    }

    private var isDragging = false
    private var isArmed = false

    private func applyGripLook() {
        if isArmed {
            grip.backgroundColor = UIColor.white.withAlphaComponent(0.35)
            grip.transform = CGAffineTransform(scaleX: 1, y: 0.6)
        } else if isDragging {
            grip.backgroundColor = Theme.accent
            grip.transform = CGAffineTransform(scaleX: 1.4, y: 1.2)
        } else {
            grip.backgroundColor = Theme.secondaryText.withAlphaComponent(0.45)
            grip.transform = .identity
        }
    }

    /// The hairline is thin to look at but catches a finger 12 points either side of it.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -6, dy: 0).contains(point)
    }

    override func accessibilityIncrement() {
        onAccessibilityAdjust?(40)
    }

    override func accessibilityDecrement() {
        onAccessibilityAdjust?(-40)
    }
}
