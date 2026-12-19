import UIKit

/// The full-screen stage: the picture and the chat are placed by arithmetic rather than by a stack,
/// since every layout is a plain division of one rectangle and the chat measures itself from the
/// frame it is given. The view spans the window; the two panes are its only children.
@MainActor
final class FullscreenChatStageView: UIView {
    let videoPane = UIView()
    let chatPane = UIView()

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

    private static let inset: CGFloat = 12
    /// Room kept beside the floating picture for the layout chip, which holds the window's top-right corner.
    private static let chipClearance: CGFloat = 52
    static let minimumOverlayWidth: CGFloat = 160

    private let overlayResizeHandle = OverlayResizeHandleView()
    private lazy var overlayResizePan = UIPanGestureRecognizer(target: self, action: #selector(handleOverlayResizePan(_:)))
    private var overlayDragStartWidth: CGFloat = 0

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        videoPane.backgroundColor = .black
        videoPane.clipsToBounds = true
        chatPane.backgroundColor = .clear
        addSubview(videoPane)
        addSubview(chatPane)
        overlayResizeHandle.isHidden = true
        overlayResizeHandle.addGestureRecognizer(overlayResizePan)
        overlayResizeHandle.onAccessibilityAdjust = { [weak self] delta in self?.adjustOverlayWidth(by: delta) }
        addSubview(overlayResizeHandle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: safeAreaInsets)
        var video = bounds
        var chat = CGRect.zero
        switch layout {
        case .glass:
            video = bounds
            let width = resolvedOverlayWidth(in: area).rounded(.down)
            chat = CGRect(
                x: overlayEdge == .leading
                    ? (area.minX + Self.inset).rounded(.up)
                    : (area.maxX - Self.inset - width).rounded(.down),
                y: area.minY + Self.inset,
                width: width,
                height: max(0, area.height - 2 * Self.inset)
            )
        case .page:
            if bounds.width > bounds.height {
                let width = atMost(chatWidth, area.width - 280)
                chat = CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
                if case .vertical(_, let maxX)? = fold, area.maxX - maxX >= 240 {
                    chat = CGRect(x: maxX, y: area.minY, width: area.maxX - maxX, height: area.height)
                }
                video = CGRect(x: area.minX, y: area.minY, width: max(0, chat.minX - area.minX), height: area.height)
            } else {
                let height = min(area.height, area.width * 9 / 16).rounded(.down)
                video = CGRect(x: area.minX, y: area.minY, width: area.width, height: height)
                chat = CGRect(x: area.minX, y: video.maxY, width: area.width, height: max(0, area.maxY - video.maxY))
            }
        case .band:
            let height = atMost(band, area.height - 120)
            var picture = max(0, (area.maxY - height).rounded(.down))
            var chatTop = picture
            if case .horizontal(_, let maxY)? = fold, bounds.maxY - maxY >= 150 {
                chatTop = maxY
                picture = maxY
            }
            video = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: picture)
            chat = CGRect(x: bounds.minX, y: chatTop, width: bounds.width, height: max(0, bounds.maxY - chatTop))
        case .focus:
            chat = bounds
            let width = atMost(Self.focusCardWidth(in: bounds.size, area: area), area.width - 2 * Self.inset).rounded(.down)
            video = CGRect(
                x: max(area.minX + Self.inset, area.maxX - Self.inset - Self.chipClearance - width),
                y: area.minY + Self.inset,
                width: width,
                height: (width * 9 / 16).rounded(.down)
            )
        case .ticker:
            video = bounds
        }
        if hidesChat {
            chat = .zero
            video = bounds
        }
        videoPane.frame = video.integral
        chatPane.frame = chat.integral
        videoPane.isHidden = video.isEmpty
        chatPane.isHidden = chat.isEmpty
        layoutOverlayResizeHandle(in: chat.integral)
    }

    /// Fades the Overlay card's handle in or out of sight. It keeps catching a finger while faded, so the card's edge
    /// can be dragged straight away; the touch wakes it.
    func setOverlayResizeHandleRevealed(_ revealed: Bool, animated: Bool) {
        overlayResizeHandle.setRevealed(revealed, animated: animated)
    }

    private func layoutOverlayResizeHandle(in chat: CGRect) {
        let shows = layout == .glass && !hidesChat && !chat.isEmpty
        overlayResizeHandle.isHidden = !shows
        guard shows else { return }
        let edgeX = overlayEdge == .leading ? chat.maxX : chat.minX
        overlayResizeHandle.frame = CGRect(
            x: edgeX - OverlayResizeHandleView.hitWidth / 2,
            y: chat.minY,
            width: OverlayResizeHandleView.hitWidth,
            height: chat.height
        )
        bringSubviewToFront(overlayResizeHandle)
    }

    private func resolvedOverlayWidth(in area: CGRect) -> CGFloat {
        let available = area.width - 2 * Self.inset
        let width = overlayWidth > 0 ? overlayWidth : chatWidth * overlayScale
        return max(0, min(width, available))
    }

    private func clampedOverlayWidth(_ proposed: CGFloat, in area: CGRect) -> CGFloat {
        let available = max(Self.minimumOverlayWidth, area.width - 2 * Self.inset)
        let minimum = min(Self.minimumOverlayWidth, available)
        return min(available, max(minimum, proposed))
    }

    @objc private func handleOverlayResizePan(_ recognizer: UIPanGestureRecognizer) {
        let area = bounds.inset(by: safeAreaInsets)
        onOverlayResizeActivity?()
        switch recognizer.state {
        case .began:
            overlayDragStartWidth = resolvedOverlayWidth(in: area)
            overlayResizeHandle.setDragging(true)
        case .changed:
            let translation = recognizer.translation(in: self).x
            let proposed = overlayEdge == .trailing ? overlayDragStartWidth - translation : overlayDragStartWidth + translation
            overlayWidth = clampedOverlayWidth(proposed, in: area)
            setNeedsLayout()
            layoutIfNeeded()
        default:
            overlayResizeHandle.setDragging(false)
            let committed = clampedOverlayWidth(resolvedOverlayWidth(in: area), in: area)
            overlayWidth = committed
            setNeedsLayout()
            onOverlayWidthChange?(committed)
        }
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
        UIView.animate(withDuration: 0.15) {
            self.grip.backgroundColor = dragging ? Theme.accent : Theme.secondaryText.withAlphaComponent(0.45)
            self.grip.transform = dragging ? CGAffineTransform(scaleX: 1.4, y: 1.2) : .identity
        }
    }

    override func accessibilityIncrement() {
        onAccessibilityAdjust?(40)
    }

    override func accessibilityDecrement() {
        onAccessibilityAdjust?(-40)
    }
}
