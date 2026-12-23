import UIKit
import EmbrCore

/// The one line of chat the ticker layout shows: who said it and what, or the system's own line for
/// a subscription, raid or announcement.
nonisolated struct ChatTickerContent: Equatable, Sendable {
    let author: String?
    let authorColor: ChatColor?
    let text: String
    let isNotice: Bool
    let isAction: Bool

    init(message: ChatMessage) {
        authorColor = message.author.color
        if let notice = message.notice {
            author = nil
            text = notice.systemMessage
            isNotice = true
            isAction = false
            return
        }
        author = message.author.displayName
        text = message.plainText
        isNotice = false
        isAction = message.isAction
    }
}

/// A single line of the conversation along the bottom of a full-screen stream: the newest message,
/// tappable to bring the chat itself back. Each message replaces the last with a short rise, so a
/// busy chat reads as one line that keeps moving rather than a wall of text.
@MainActor
final class ChatTickerView: UIControl {
    static let height: CGFloat = 44

    var onExpand: (() -> Void)?

    private let backdrop = Glass.view(cornerRadius: ChatTickerView.height / 2, tint: UIColor.black.withAlphaComponent(0.35))
    private let icon = UIImageView(image: UIImage(systemName: "bubble.left.fill"))
    private let label = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.up"))
    private var lastShown: ChatTickerContent?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        overrideUserInterfaceStyle = .dark
        clipsToBounds = true
        layer.cornerRadius = Self.height / 2
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
        hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: Self.height / 2))
        build()
        addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onExpand?()
        }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "Show Chat")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ content: ChatTickerContent, animated: Bool) {
        guard content != lastShown else { return }
        let first = lastShown == nil
        lastShown = content
        label.attributedText = attributed(content)
        accessibilityValue = content.author.map { "\($0): \(content.text)" } ?? content.text
        guard animated, !first, !Motion.reduced else { return }
        label.transform = CGAffineTransform(translationX: 0, y: 8)
        label.alpha = 0
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut]) {
            self.label.transform = .identity
            self.label.alpha = 1
        }
    }

    private func attributed(_ content: ChatTickerContent) -> NSAttributedString {
        let text = NSMutableAttributedString()
        let body = UIFont.preferredFont(forTextStyle: .subheadline)
        if let author = content.author {
            let name = content.isAction ? "\(author) \(content.text)" : "\(author): "
            let color = Theme.readableUsernameColor(content.authorColor)
            let weight: UIFont.Weight = content.isAction ? .regular : .semibold
            let nameFont = content.isAction
                ? UIFont.italicSystemFont(ofSize: body.pointSize)
                : UIFont.systemFont(ofSize: body.pointSize, weight: weight)
            text.append(NSAttributedString(string: name, attributes: [.font: nameFont, .foregroundColor: color]))
            if content.isAction { return text }
        }
        let color: UIColor = content.isNotice ? Theme.accent : Theme.primaryText
        text.append(NSAttributedString(string: content.text, attributes: [.font: body, .foregroundColor: color]))
        return text
    }

    private func build() {
        backdrop.isUserInteractionEnabled = false
        addSubview(backdrop)
        icon.tintColor = Theme.secondaryText
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.primaryText
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        chevron.tintColor = Theme.secondaryText
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption2, scale: .small)
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(icon)
        addSubview(label)
        addSubview(chevron)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
}
