import AVFoundation
import UIKit

/// A view whose layer is an `AVPlayerLayer`, so the video resizes with Auto Layout and animations.
final class ClipPlayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        guard let layer = layer as? AVPlayerLayer else { fatalError("ClipPlayerView's layer is always an AVPlayerLayer") }
        return layer
    }
}

/// A vertical gradient that follows its view's size.
final class GradientView: UIView {
    override static var layerClass: AnyClass { CAGradientLayer.self }

    init(colors: [UIColor]) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        (layer as? CAGradientLayer)?.colors = colors.map(\.cgColor)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A short dark capsule that flashes a symbol and a caption over the video.
final class ClipPill: UIView {
    private let icon = UIImageView()
    private let caption = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.55)
        layer.cornerRadius = 17
        layer.cornerCurve = .continuous
        alpha = 0
        isUserInteractionEnabled = false
        icon.tintColor = .white
        icon.contentMode = .center
        caption.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        caption.textColor = .white
        let stack = UIStackView(arrangedSubviews: [icon, caption])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(symbol: String?, text: String) {
        icon.image = symbol.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)) }
        icon.isHidden = symbol == nil
        caption.text = text
    }
}

/// A round glass button with a caption under it, for the feed's side rail.
final class ClipRailButton: UIControl {
    private let circle = Glass.view(cornerRadius: 26, interactive: true)
    private let icon = UIImageView()
    private let caption = UILabel()

    init(symbol: String, title: String) {
        super.init(frame: .zero)
        icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold))
        icon.tintColor = .white
        icon.contentMode = .center
        circle.isUserInteractionEnabled = false
        circle.layer.borderWidth = 0.5
        circle.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        caption.text = title
        caption.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .semibold), maximumPointSize: 18)
        caption.adjustsFontForContentSizeCategory = true
        caption.textColor = UIColor.white.withAlphaComponent(0.92)
        caption.textAlignment = .center
        caption.numberOfLines = 1
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.75
        caption.layer.shadowColor = UIColor.black.cgColor
        caption.layer.shadowOpacity = 0.5
        caption.layer.shadowRadius = 4
        caption.layer.shadowOffset = .zero
        caption.isUserInteractionEnabled = false
        accessibilityLabel = title
        accessibilityTraits = .button
        isAccessibilityElement = true
        [circle, icon, caption].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            circle.topAnchor.constraint(equalTo: topAnchor),
            circle.centerXAnchor.constraint(equalTo: centerXAnchor),
            circle.widthAnchor.constraint(equalToConstant: 52),
            circle.heightAnchor.constraint(equalToConstant: 52),
            icon.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            caption.topAnchor.constraint(equalTo: circle.bottomAnchor, constant: 6),
            caption.leadingAnchor.constraint(equalTo: leadingAnchor),
            caption.trailingAnchor.constraint(equalTo: trailingAnchor),
            caption.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { applyPressed(isHighlighted) }
    }

    /// Changes what the button shows, bouncing its symbol when `bounces` and motion is welcome.
    func set(symbol: String, title: String, tint: UIColor, bounces: Bool) {
        icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold))
        icon.tintColor = tint
        caption.text = title
        accessibilityLabel = title
        if bounces, !Motion.reduced {
            icon.addSymbolEffect(.bounce)
        }
    }

    private func applyPressed(_ pressed: Bool) {
        let changes = {
            self.transform = pressed ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity
            self.alpha = pressed ? 0.85 : 1
        }
        if Motion.reduced {
            changes()
        } else {
            UIView.animate(withDuration: 0.15, animations: changes)
        }
    }

    /// A plain control fires only touch events, so VoiceOver's activation sends the same tap.
    override func accessibilityActivate() -> Bool {
        sendActions(for: .touchUpInside)
        return true
    }
}

/// The channel's name over a clip, which opens the channel when the room knows where it lives. Its
/// touch area reaches the 44-point minimum, since a name in headline type is barely 22 points tall.
final class ClipChannelButton: UIButton {
    private static let minimumTarget: CGFloat = 44

    init() {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        configuration.baseForegroundColor = .white
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 4
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 17, weight: .bold))
            return attributes
        }
        self.configuration = configuration
        contentHorizontalAlignment = .leading
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 4
        layer.shadowOffset = .zero
        isPointerInteractionEnabled = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the name, with a chevron and a touch target when it leads somewhere and as plain text when not.
    func set(name: String, opens: Bool) {
        configuration?.title = name
        configuration?.image = opens
            ? UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote).applying(UIImage.SymbolConfiguration(weight: .bold)))
            : nil
        isUserInteractionEnabled = opens
        accessibilityTraits = opens ? .button : .staticText
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let grow = max(0, (Self.minimumTarget - bounds.height) / 2)
        return bounds.insetBy(dx: -8, dy: -grow).contains(point)
    }
}
