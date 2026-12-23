import UIKit

/// The seam under a full-screen stream whose chat runs as a band along the bottom edge: a hairline
/// with a grip, wide enough to catch a finger, and adjustable with VoiceOver.
@MainActor
final class BandDividerView: UIView {
    static let hitHeight: CGFloat = 18

    /// A solid grey, since the grip lies half on a black picture and half on the chat's own page.
    private static let restingGrip = UIColor.systemGray2

    var onAccessibilityAdjust: ((CGFloat) -> Void)?

    private let line = UIView()
    private let grip = UIView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        line.backgroundColor = Theme.surfaceElevated
        line.translatesAutoresizingMaskIntoConstraints = false
        grip.backgroundColor = Self.restingGrip
        grip.layer.cornerRadius = 2.5
        grip.layer.cornerCurve = .continuous
        grip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        addSubview(grip)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
            grip.centerXAnchor.constraint(equalTo: centerXAnchor),
            grip.centerYAnchor.constraint(equalTo: centerYAnchor),
            grip.widthAnchor.constraint(equalToConstant: 44),
            grip.heightAnchor.constraint(equalToConstant: 5)
        ])
        addInteraction(UIPointerInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Chat Height")
        accessibilityTraits = .adjustable
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setDragging(_ dragging: Bool) {
        UIView.animate(withDuration: 0.15) {
            self.grip.backgroundColor = dragging ? Theme.accent : Self.restingGrip
            self.grip.transform = dragging ? CGAffineTransform(scaleX: 1.2, y: 1.4) : .identity
        }
    }

    override func accessibilityIncrement() {
        onAccessibilityAdjust?(40)
    }

    override func accessibilityDecrement() {
        onAccessibilityAdjust?(-40)
    }
}

extension BandDividerView: UIPointerInteractionDelegate {
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .highlight(UITargetedPreview(view: grip)))
    }
}
