import UIKit

/// The glass between the picture and the top of the screen: it blurs the picture's reflection (`PictureMirrorView`) and
/// darkens toward the top, so the clock and the battery stay readable over a white stream. The glass is larger than what
/// is seen of it: its bright rim stays out of sight, and at the seam it blurs the picture and its reflection together.
final class PictureReflectionView: UIView {
    private let glass = UIVisualEffectView(effect: PictureReflectionView.effect)
    private let shade = ShadeView()
    private static let overhang: CGFloat = 40

    private static var effect: UIVisualEffect {
        if #available(iOS 26, *) { UIGlassEffect(style: .regular) } else { UIBlurEffect(style: .dark) }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        glass.overrideUserInterfaceStyle = .dark
        if #available(iOS 26, *) { glass.cornerConfiguration = .corners(radius: 0) }
        addSubview(glass)
        addSubview(shade)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds.insetBy(dx: -Self.overhang, dy: -Self.overhang)
        shade.frame = bounds
    }

    private final class ShadeView: UIView {
        override static var layerClass: AnyClass { CAGradientLayer.self }

        override init(frame: CGRect) {
            super.init(frame: frame)
            (layer as! CAGradientLayer).colors = [UIColor.black.withAlphaComponent(0.5).cgColor, UIColor.black.withAlphaComponent(0).cgColor]
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }
    }
}
