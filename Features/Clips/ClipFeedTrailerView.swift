import UIKit

/// The card a room's feed shows when the tape runs out. Endless feeds have no such screen, which is
/// exactly why a tape of the channels someone follows should: it says the feed is over and offers a
/// way back in rather than serving the same clips again.
@MainActor
final class ClipFeedTrailerView: UIView {
    private let card = Glass.view(cornerRadius: 22, tint: UIColor.black.withAlphaComponent(0.55))

    init(trailer: ClipFeedTrailer) {
        super.init(frame: .zero)

        let title = UILabel()
        title.text = trailer.title
        title.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .white
        title.textAlignment = .center
        title.numberOfLines = 0
        title.accessibilityTraits = .header

        let message = UILabel()
        message.text = trailer.message
        message.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        message.adjustsFontForContentSizeCategory = true
        message.textColor = UIColor.white.withAlphaComponent(0.75)
        message.textAlignment = .center
        message.numberOfLines = 0

        let actions = UIStackView()
        actions.axis = .vertical
        actions.spacing = 8
        actions.alignment = .fill
        for action in trailer.actions {
            var configuration = UIButton.Configuration.filled()
            configuration.title = action.title
            configuration.cornerStyle = .large
            configuration.background.backgroundColor = UIColor.white.withAlphaComponent(0.16)
            configuration.baseForegroundColor = .white
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 18)
            let button = UIButton(configuration: configuration)
            button.addAction(UIAction { _ in action.handler() }, for: .touchUpInside)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            actions.addArrangedSubview(button)
        }

        let stack = UIStackView(arrangedSubviews: [title, message, actions])
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(16, after: message)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        card.contentView.addSubview(stack)
        let content = card.contentView
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -22),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
        ])

        isAccessibilityElement = false
        accessibilityLabel = trailer.title
        accessibilityViewIsModal = true
        UIAccessibility.post(notification: .layoutChanged, argument: title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
