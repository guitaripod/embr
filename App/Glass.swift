import UIKit

@MainActor
enum Glass {
    /// A Liquid Glass background view (iOS 26+) to place behind content, with a
    /// material fallback on older systems. Add content to the returned view's
    /// `contentView`, or place it behind sibling content.
    static func view(cornerRadius: CGFloat = 0, tint: UIColor? = nil, interactive: Bool = false) -> UIVisualEffectView {
        let effectView: UIVisualEffectView
        if #available(iOS 26.0, tvOS 26.0, *) {
            let glass = UIGlassEffect()
            glass.tintColor = tint
            glass.isInteractive = interactive
            effectView = UIVisualEffectView(effect: glass)
        } else {
            effectView = UIVisualEffectView(effect: UIBlurEffect(style: fallbackBlurStyle))
            if let tint {
                effectView.contentView.backgroundColor = tint.withAlphaComponent(0.18)
            }
        }
        effectView.translatesAutoresizingMaskIntoConstraints = false
        if cornerRadius > 0 {
            effectView.layer.cornerRadius = cornerRadius
            effectView.layer.cornerCurve = .continuous
            effectView.clipsToBounds = true
        }
        return effectView
    }

    /// Glass for a view that is light in light mode, as the message field is: before Liquid Glass its material follows the
    /// appearance, where `view` stays dark for what lies over a picture.
    static func adaptiveView(cornerRadius: CGFloat = 0) -> UIVisualEffectView {
        let glass = view(cornerRadius: cornerRadius)
        #if os(iOS)
        if !isAvailable { glass.effect = UIBlurEffect(style: .systemChromeMaterial) }
        #endif
        return glass
    }

    /// Whether real Liquid Glass is available; useful to drop opaque fills that
    /// would otherwise defeat the translucency.
    static var isAvailable: Bool {
        if #available(iOS 26.0, tvOS 26.0, *) { return true }
        return false
    }

    /// The material behind glass on systems before Liquid Glass. tvOS has no chrome materials.
    private static var fallbackBlurStyle: UIBlurEffect.Style {
        #if os(tvOS)
        .dark
        #else
        .systemChromeMaterialDark
        #endif
    }
}
