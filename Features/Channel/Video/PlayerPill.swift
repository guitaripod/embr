import UIKit

/// One line in a capsule over the picture that says what is going on, and what a tap on it does about it.
@MainActor
final class PlayerPill: UIButton {
    struct Content: Equatable {
        var text: String
        var symbol: String
        /// Whether a tap does something.
        var isAction: Bool
        /// From 0 to 1 while something is on its way.
        var progress: Double?
    }

    private(set) var content: Content?
    private let bar = UIView()

    init() {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = UIColor.black.withAlphaComponent(0.72)
        configuration.baseForegroundColor = .white
        configuration.imagePadding = 7
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 16)
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .semibold), maximumPointSize: 22)
            return attributes
        }
        self.configuration = configuration
        alpha = 0
        isUserInteractionEnabled = false
        clipsToBounds = true
        accessibilityIdentifier = "player.subtitles.state"
        bar.backgroundColor = Theme.accent
        bar.isUserInteractionEnabled = false
        addSubview(bar)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ content: Content?) {
        guard content != self.content else { return }
        let appears = content != nil && self.content == nil
        self.content = content
        if let content {
            configuration?.title = content.text
            configuration?.image = UIImage(systemName: content.symbol)
            configuration?.indicator = menu == nil ? .none : .popup
            bar.isHidden = content.progress == nil
            bar.backgroundColor = Theme.accent
            setNeedsLayout()
        }
        isUserInteractionEnabled = content?.isAction ?? false
        accessibilityTraits = content?.isAction == true ? .button : .staticText
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = content == nil ? 0 : 1
        }
        if appears, let content { UIAccessibility.post(notification: .announcement, argument: content.text) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        let share = content?.progress ?? 0
        bar.frame = CGRect(x: 0, y: bounds.height - 2.5, width: bounds.width * min(1, max(0, share)), height: 2.5)
        bringSubviewToFront(bar)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        content?.isAction == true && bounds.insetBy(dx: -6, dy: -6).contains(point)
    }
}
