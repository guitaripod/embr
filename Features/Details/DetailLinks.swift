import UIKit

/// Rows on one card, each a symbol, a title, a line under it and a chevron, opening something when tapped.
@MainActor
final class LinkList: UIView {
    struct Row {
        let title: String
        let subtitle: String?
        let symbol: String
        let action: () -> Void
    }

    init(_ rows: [Row]) {
        super.init(frame: .zero)
        let card = DetailStyle.card()
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        for (index, row) in rows.enumerated() {
            stack.addArrangedSubview(LinkRow(row, separated: index < rows.count - 1))
        }
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
private final class LinkRow: UIControl {
    private let action: () -> Void

    init(_ row: LinkList.Row, separated: Bool) {
        action = row.action
        super.init(frame: .zero)
        let icon = UIImageView(image: UIImage(systemName: row.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)))
        icon.tintColor = Theme.accent
        icon.contentMode = .center
        icon.translatesAutoresizingMaskIntoConstraints = false
        let title = DetailStyle.label(.body, size: 16, weight: .semibold, lines: 2)
        title.text = row.title
        let subtitle = DetailStyle.label(.caption1, size: 12, weight: .regular, color: Theme.secondaryText)
        subtitle.text = row.subtitle
        subtitle.isHidden = row.subtitle?.isEmpty ?? true
        let words = UIStackView(arrangedSubviews: [title, subtitle])
        words.axis = .vertical
        words.spacing = 1
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let line = UIStackView(arrangedSubviews: [icon, words, chevron])
        line.spacing = 12
        line.alignment = .center
        line.isUserInteractionEnabled = false
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 26),
            line.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
        ])
        if separated {
            let rule = UIView()
            rule.backgroundColor = .separator
            rule.isUserInteractionEnabled = false
            rule.translatesAutoresizingMaskIntoConstraints = false
            addSubview(rule)
            NSLayoutConstraint.activate([
                rule.heightAnchor.constraint(equalToConstant: 1 / max(UITraitCollection.current.displayScale, 1)),
                rule.leadingAnchor.constraint(equalTo: words.leadingAnchor),
                rule.trailingAnchor.constraint(equalTo: trailingAnchor),
                rule.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.action()
        }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = [row.title, row.subtitle].compactMap { $0 }.joined(separator: ", ")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? Theme.surfaceElevated : .clear }
    }
}

/// A full-width button in a card, for a link out or a next step.
@MainActor
final class DetailLinkButton: UIButton {
    init(title: String, subtitle: String? = nil, symbol: String, action: @escaping () -> Void) {
        super.init(frame: .zero)
        var config = UIButton.Configuration.gray()
        config.title = title
        config.subtitle = subtitle
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.imagePadding = 10
        config.cornerStyle = .large
        config.baseForegroundColor = Theme.primaryText
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        config.titleAlignment = .leading
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = DetailStyle.font(.body, size: 16, weight: .semibold)
            return attributes
        }
        configuration = config
        contentHorizontalAlignment = .leading
        addAction(UIAction { _ in
            Haptics.selection()
            action()
        }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A small line naming where a page's facts came from.
@MainActor
final class SourceFootnote: UILabel {
    init(_ text: String) {
        super.init(frame: .zero)
        font = DetailStyle.font(.caption2, size: 11, weight: .regular)
        adjustsFontForContentSizeCategory = true
        textColor = Theme.secondaryText
        numberOfLines = 0
        textAlignment = .center
        self.text = text
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
