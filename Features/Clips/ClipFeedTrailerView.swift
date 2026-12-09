import UIKit

/// The card a room's feed shows when the tape runs out. Endless feeds have no such screen, which is
/// exactly why a tape of the channels someone follows should: it says the feed is over and offers a
/// way back in rather than serving the same clips again. Its copy is replaced each time it appears,
/// because what is left to do changes as the sweep covers more channels.
@MainActor
final class ClipFeedTrailerView: UIView {
    private let card = Glass.view(cornerRadius: 22, tint: UIColor.black.withAlphaComponent(0.55))
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let actions = UIStackView()

    init(trailer: ClipFeedTrailer) {
        super.init(frame: .zero)

        titleLabel.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header

        messageLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0

        actions.axis = .vertical
        actions.spacing = 8
        actions.alignment = .fill

        let stack = UIStackView(arrangedSubviews: [titleLabel, messageLabel, actions])
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(16, after: messageLabel)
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
        accessibilityViewIsModal = true
        apply(trailer)
    }

    /// Replaces the card's title, message and actions with what the room can offer now.
    func apply(_ trailer: ClipFeedTrailer) {
        titleLabel.text = trailer.title
        messageLabel.text = trailer.message
        accessibilityLabel = trailer.title
        for view in actions.arrangedSubviews {
            actions.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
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
            button.accessibilityLabel = action.title
            actions.addArrangedSubview(button)
        }
        UIAccessibility.post(notification: .layoutChanged, argument: titleLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
