import EmbrCore
import UIKit

/// What one capsule in the Chats strip shows; the strip redraws a capsule only when this changes.
struct ChatChip: Equatable {
    var title: String
    /// Whether the capsule writes its name, or leaves it to its symbol where room is short.
    var showsTitle = true
    var symbol: String?
    var count = 0
    var alert = false
    var isSelected = false
    var avatar: URL?
    var isLive = false
    /// Whether the chat wears colors of its own, which outline its capsule at rest.
    var isStyled = false
    var capsule = ChatCapsule.plain
    var paint: ChatStyle.CapsulePaint
    var isDark: Bool

    /// What decides the capsule's width: a count that only changes value or color is redrawn in place, without asking
    /// the strip to measure its capsules again.
    var widthKey: String {
        "\(title)|\(showsTitle)|\(symbol ?? "")|\(avatar != nil)|\(ChatChipCell.badgeText(count)?.count ?? 0)"
    }

    func figure(id: String, frame: CGRect, isPressed: Bool) -> ChatCapsuleFigure {
        ChatCapsuleFigure(
            id: id, frame: frame, capsule: capsule, paint: paint, isSelected: isSelected, isPressed: isPressed, isDark: isDark,
            fill: ChatCapsule.fill(unread: count)
        )
    }
}

/// A capsule in the Chats strip: a chat's name, or Mentions, with a count of what arrived out of sight. The capsule is
/// always round at its ends, however tall the reader's letters make it. One with an effect is drawn by the strip's stage
/// (`ChatCapsuleStageView`), and this cell then only writes on it.
@MainActor
final class ChatChipCell: UICollectionViewCell {
    private let body = UIView()
    private var shownSymbol: String? = ""
    private let icon = UIImageView()
    private let avatar = UIImageView()
    private let titleLabel = UILabel()
    private let badge = BadgeLabel()
    private let row = UIStackView()
    private var shownAvatar: URL?
    private var avatarTask: Task<Void, Never>?
    private var chip: ChatChip?
    private static let avatarSide: CGFloat = 22
    private var rowLeading: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        body.layer.cornerCurve = .circular
        body.isUserInteractionEnabled = false
        contentView.addSubview(body)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        titleLabel.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        badge.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        badge.textAlignment = .center
        badge.layer.cornerRadius = 9
        badge.layer.masksToBounds = true
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.backgroundColor = Theme.surface
        avatar.layer.cornerRadius = Self.avatarSide / 2
        avatar.layer.borderWidth = 1.5
        avatar.isHidden = true
        [icon, avatar, titleLabel, badge].forEach(row.addArrangedSubview)
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        rowLeading = row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14)
        NSLayoutConstraint.activate([
            badge.heightAnchor.constraint(equalToConstant: 18),
            badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            avatar.widthAnchor.constraint(equalToConstant: Self.avatarSide),
            avatar.heightAnchor.constraint(equalToConstant: Self.avatarSide),
            rowLeading,
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        hoverStyle = UIHoverStyle(effect: .highlight, shape: .capsule)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        body.bounds = CGRect(origin: .zero, size: contentView.bounds.size)
        body.center = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        body.layer.cornerRadius = contentView.bounds.height / 2
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let shape: CGAffineTransform = isHighlighted ? .init(scaleX: 0.95, y: 0.95) : .identity
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.4, delay: 0, usingSpringWithDamping: isHighlighted ? 1 : 0.55, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.contentView.transform = shape
            }
        }
    }

    nonisolated static func badgeText(_ count: Int) -> String? {
        count == 0 ? nil : count > 99 ? "99+" : "\(count)"
    }

    /// Lets the strip's stage draw the capsule, or draws it here again.
    func setDrawnByStage(_ drawn: Bool) {
        if body.isHidden != drawn { body.isHidden = drawn }
    }

    /// Shows a chip, its colors melting from the ones before when `animated`.
    func show(_ next: ChatChip, animated: Bool) {
        let changes = chip != nil && animated && chip?.paint != next.paint || chip?.isSelected != next.isSelected
        write(next)
        chip = next
        guard changes, animated, window != nil else {
            paint(next)
            return
        }
        UIView.transition(with: row, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]) {
            self.paintLetters(next)
        }
        UIView.animate(withDuration: 0.3, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.paintBody(next)
        }
    }

    /// What stands in the capsule changes at once, also in the middle of a turn of the window: a stack that is told to hide a
    /// view inside an animation, and to show it again before that is over, keeps it hidden at the width it had.
    private func write(_ next: ChatChip) {
        UIView.performWithoutAnimation { fill(with: next) }
    }

    private func fill(with next: ChatChip) {
        showAvatar(next.avatar)
        if titleLabel.text != next.title { titleLabel.text = next.title }
        if titleLabel.isHidden == next.showsTitle { titleLabel.isHidden = !next.showsTitle }
        if next.symbol != shownSymbol {
            shownSymbol = next.symbol
            icon.image = next.symbol.flatMap { UIImage(systemName: $0) }
            icon.isHidden = next.symbol == nil
        }
        if badge.isHidden != (next.count == 0) { badge.isHidden = next.count == 0 }
        let text = Self.badgeText(next.count)
        if badge.text != text { badge.text = text }
        accessibilityLabel = next.isLive ? String(localized: "\(next.title), live") : next.title
        accessibilityValue = next.count > 0 ? String(localized: "\(next.count) unread") : nil
        accessibilityTraits = next.isSelected ? [.button, .selected] : .button
    }

    private func paint(_ next: ChatChip) {
        paintLetters(next)
        paintBody(next)
    }

    private func paintLetters(_ next: ChatChip) {
        let paint = next.paint
        let text = (next.isSelected ? paint.selectedText : paint.text).uiColor
        titleLabel.textColor = text
        icon.tintColor = next.isSelected ? text : paint.colors[0].uiColor
        avatar.layer.borderColor = next.isLive ? (next.isSelected ? text : Theme.liveDot).cgColor : UIColor.clear.cgColor
        switch (next.alert, next.isSelected) {
        case (true, true):
            badge.backgroundColor = text
            badge.textColor = paint.selectedFill.uiColor
        case (true, false):
            badge.backgroundColor = paint.selectedFill.uiColor
            badge.textColor = paint.selectedText.uiColor
        default:
            badge.backgroundColor = text.withAlphaComponent(0.16)
            badge.textColor = text
        }
    }

    private func paintBody(_ next: ChatChip) {
        body.backgroundColor = (next.isSelected ? next.paint.selectedFill : next.paint.fill).uiColor
        body.layer.borderColor = next.paint.colors[0].uiColor.withAlphaComponent(0.85).cgColor
        body.layer.borderWidth = next.isStyled && !next.isSelected ? 1.5 : 0
    }

    /// Shows the channel's picture before its name, ringed in red while the channel is live.
    private func showAvatar(_ url: URL?) {
        guard url != shownAvatar else { return }
        shownAvatar = url
        avatarTask?.cancel()
        avatar.image = nil
        avatar.isHidden = url == nil
        rowLeading.constant = url == nil ? 14 : 7
        guard let url else { return }
        let images = AppContainer.shared.images
        let scale = traitCollection.displayScale
        if let cached = images.cachedAvatar(for: url, side: Self.avatarSide, scale: scale) {
            avatar.image = cached
            return
        }
        avatarTask = Task { [weak self] in
            let image = await images.avatarImage(for: url, side: Self.avatarSide, scale: scale)
            guard let self, !Task.isCancelled, self.shownAvatar == url else { return }
            self.avatar.image = image
        }
    }
}

/// A count in a capsule, padded so a one-digit count reads as a circle and longer ones grow.
final class BadgeLabel: UILabel {
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 10, height: size.height)
    }
}
