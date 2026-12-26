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

/// The clip's own picture, blurred, in the room the video leaves above and below it.
final class ClipLetterbox: UIView {
    private let picture = UIImageView()
    /// Dims the picture behind an upright clip as far as a dark blur over it would. The picture is blurred already, so a
    /// live blur on every page only cost time.
    private let dim = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        dim.backgroundColor = UIColor(white: 0.06, alpha: 0.66)
        [picture, dim].forEach {
            $0.frame = bounds
            $0.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview($0)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: UIImage?) {
        picture.image = image.flatMap { Self.blurred($0) } ?? image
    }

    /// A card in the sideways room is mostly video, and shows the picture faintly and undimmed.
    func setCard(_ card: Bool) {
        picture.alpha = card ? 0.45 : 1
        dim.isHidden = card
    }

    /// The blurred picture, made once per image and kept: a live blur view under a running player is a
    /// full-screen re-composite every frame.
    private static let blurredCache: NSCache<NSNumber, UIImage> = {
        let cache = NSCache<NSNumber, UIImage>()
        cache.countLimit = 48
        return cache
    }()

    private static func blurred(_ image: UIImage) -> UIImage? {
        let key = NSNumber(value: image.hashValue)
        if let cached = blurredCache.object(forKey: key) { return cached }
        guard let blurred = ClipBackdrop.blurred(image) else { return nil }
        blurredCache.setObject(blurred, forKey: key)
        return blurred
    }
}

/// What stands over a clip that would not play: the reason, and the button that tries it again.
final class ClipErrorCard: UIView {
    let retryButton = UIButton(configuration: .filled())

    override init(frame: CGRect) {
        super.init(frame: frame)
        let glass = Glass.view(cornerRadius: 22, tint: UIColor.black.withAlphaComponent(0.35))
        glass.layer.borderWidth = 0.5
        glass.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
        let label = UILabel()
        label.text = String(localized: "This clip can't be played right now.", comment: "Clip feed error")
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .body)
        label.textAlignment = .center
        label.numberOfLines = 0
        configureRetry()
        let stack = UIStackView(arrangedSubviews: [label, retryButton])
        stack.axis = .vertical
        stack.spacing = 18
        stack.alignment = .center
        [glass, stack].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            label.widthAnchor.constraint(equalTo: stack.widthAnchor),
            retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func configureRetry() {
        var configuration = UIButton.Configuration.filled()
        configuration.title = String(localized: "Try Again", comment: "Clip feed retry button")
        configuration.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        )
        configuration.imagePadding = 8
        configuration.baseBackgroundColor = Theme.accent
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 24)
        retryButton.configuration = configuration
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
