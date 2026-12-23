import UIKit
import EmbrCore

/// A template on its shelf: a small chat in the style, two lines on its page with its pattern, names, typeface and
/// bubbles, and its name under it.
final class ChatStyleCard: UIControl {
    private let thumbnail = ChatBackdropView()
    private let lines = UIStackView()
    private let titleLabel = UILabel()
    private let style: ChatStyle

    static let thumbnailSize = CGSize(width: 118, height: 80)

    init(style: ChatStyle, title: String) {
        self.style = style
        super.init(frame: .zero)
        thumbnail.tileScale = 0.62
        thumbnail.show(style)
        thumbnail.layer.cornerRadius = 16
        thumbnail.layer.cornerCurve = .continuous
        thumbnail.clipsToBounds = true
        thumbnail.overrideUserInterfaceStyle = style.interfaceStyle
        thumbnail.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumbnail)

        lines.axis = .vertical
        lines.spacing = 4
        lines.alignment = .leading
        lines.isUserInteractionEnabled = false
        lines.translatesAutoresizingMaskIntoConstraints = false
        thumbnail.addSubview(lines)
        let samples = [
            ("mika", String(localized: "so cute", comment: "A sample chat line in a chat style's thumbnail")),
            ("rex", String(localized: "gg", comment: "A sample chat line in a chat style's thumbnail")),
        ]
        for (name, text) in samples { lines.addArrangedSubview(line(name: name, text: text)) }

        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.maximumContentSizeCategory = .accessibilityMedium
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            thumbnail.topAnchor.constraint(equalTo: topAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: leadingAnchor),
            thumbnail.trailingAnchor.constraint(equalTo: trailingAnchor),
            thumbnail.widthAnchor.constraint(equalToConstant: Self.thumbnailSize.width),
            thumbnail.heightAnchor.constraint(equalToConstant: Self.thumbnailSize.height),
            lines.leadingAnchor.constraint(equalTo: thumbnail.leadingAnchor, constant: 8),
            lines.trailingAnchor.constraint(lessThanOrEqualTo: thumbnail.trailingAnchor, constant: -6),
            lines.centerYAnchor.constraint(equalTo: thumbnail.centerYAnchor),
            titleLabel.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button
        render()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isSelected: Bool {
        didSet { if isSelected != oldValue { render() } }
    }

    override var isHighlighted: Bool {
        didSet { thumbnail.alpha = isHighlighted ? 0.7 : 1 }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        render()
    }

    private func render() {
        thumbnail.layer.borderColor = (isSelected ? tintColor : UIColor.separator).cgColor
        thumbnail.layer.borderWidth = isSelected ? 3 : 1 / max(1, traitCollection.displayScale)
        titleLabel.textColor = isSelected ? tintColor : Theme.primaryText
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    /// One sample line drawn the way the style draws a message, in a bubble when it has them.
    private func line(name: String, text: String) -> UIView {
        let font = style.chatFont ?? .standard
        let label = UILabel()
        let nameColor = style.nameInk(for: name, twitch: ChatColor(red: 30, green: 144, blue: 255))?.uiColor
            ?? style.paletteInk(for: name).map { Theme.readableNameColor($0.uiColor) }
            ?? Theme.readableUsernameColor(ChatColor(red: 30, green: 144, blue: 255))
        let shown = NSMutableAttributedString(string: name + style.separator.text, attributes: [
            .font: font.font(ofSize: 12, weight: .bold),
            .foregroundColor: nameColor,
        ])
        shown.append(NSAttributedString(string: text, attributes: [
            .font: font.font(ofSize: 12),
            .foregroundColor: style.readableText?.uiColor ?? Theme.primaryText,
        ]))
        label.attributedText = shown
        label.lineBreakMode = .byTruncatingTail
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        if style.nameGlow {
            label.layer.shadowColor = nameColor.cgColor
            label.layer.shadowRadius = 3
            label.layer.shadowOpacity = 0.6
            label.layer.shadowOffset = .zero
        }
        guard let bubble = style.bubbleInk?.uiColor ?? (style.bubbles ? Theme.surface : nil) else { return label }
        let card = UIView()
        card.backgroundColor = bubble
        card.layer.cornerRadius = 9
        card.layer.cornerCurve = .continuous
        label.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: card.topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -3),
            label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -7),
        ])
        return card
    }
}
