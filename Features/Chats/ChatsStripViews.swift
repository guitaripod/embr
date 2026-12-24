import UIKit
import EmbrCore

/// One chat in the Chats tab, with a slim header naming it when several are side by side.
@MainActor
final class ChatColumnView: UIView {
    var onClose: (() -> Void)?
    var onWatch: (() -> Void)?
    var onStyle: (() -> Void)?

    private let header = UIView()
    private let titleLabel = UILabel()
    private let body = UIView()
    private var headerHeight: NSLayoutConstraint!
    private let wornPill = ChatStyleWornPill()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.background
        titleLabel.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.primaryText
        let style = Self.iconButton("paintbrush.pointed", label: String(localized: "Style Chat")) { [weak self] in self?.onStyle?() }
        let watch = Self.iconButton("play.rectangle", label: String(localized: "Watch Stream")) { [weak self] in self?.onWatch?() }
        let close = Self.iconButton("xmark", label: String(localized: "Close Chat")) { [weak self] in self?.onClose?() }
        let row = UIStackView(arrangedSubviews: [titleLabel, UIView(), style, watch, close])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(row)
        header.backgroundColor = Theme.surface
        header.clipsToBounds = true
        let stack = UIStackView(arrangedSubviews: [header, body])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        headerHeight = header.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            headerHeight,
            row.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -6),
            row.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])
        wornPill.isHidden = true
        wornPill.addAction(UIAction { [weak self] _ in self?.onStyle?() }, for: .touchUpInside)
        wornPill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(wornPill)
        NSLayoutConstraint.activate([
            wornPill.topAnchor.constraint(equalTo: body.topAnchor, constant: 8),
            wornPill.centerXAnchor.constraint(equalTo: centerXAnchor),
            wornPill.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the look worn today in this chat, with the way to keep it, or nothing.
    func setWorn(_ style: ChatStyle?) {
        wornPill.show(style)
        bringSubviewToFront(wornPill)
    }

    func embed(_ content: UIView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: body.topAnchor),
            content.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
    }

    static let headerRoom: CGFloat = 40

    func setShowsHeader(_ shows: Bool) {
        headerHeight.constant = shows ? Self.headerRoom : 0
    }

    func setTitle(_ title: String) {
        titleLabel.text = title
    }

    private static func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .subheadline)
        configuration.baseForegroundColor = Theme.secondaryText
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label
        return button
    }
}

/// A chip in the Chats strip: a chat's name, or Mentions, with a count of what arrived out of sight.
@MainActor
final class ChatChipCell: UICollectionViewCell {
    private var shownSymbol: String? = ""
    private let icon = UIImageView()
    private let avatar = UIImageView()
    private let titleLabel = UILabel()
    private let badge = BadgeLabel()
    private let row = UIStackView()
    private var shownAvatar: URL?
    private var avatarTask: Task<Void, Never>?
    private static let avatarSide: CGFloat = 22
    private var rowLeading: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: 18))
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        titleLabel.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        badge.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        badge.textAlignment = .center
        badge.layer.cornerRadius = 9
        badge.layer.masksToBounds = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            badge.heightAnchor.constraint(equalToConstant: 18),
            badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
        ])
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.backgroundColor = Theme.surface
        avatar.layer.cornerRadius = Self.avatarSide / 2
        avatar.layer.borderWidth = 1.5
        avatar.isHidden = true
        avatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: Self.avatarSide),
            avatar.heightAnchor.constraint(equalToConstant: Self.avatarSide),
        ])
        [icon, avatar, titleLabel, badge].forEach(row.addArrangedSubview)
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        rowLeading = row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14)
        NSLayoutConstraint.activate([
            rowLeading,
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    nonisolated static func badgeText(_ count: Int) -> String? {
        count == 0 ? nil : count > 99 ? "99+" : "\(count)"
    }

    /// Shows the channel's picture before its name, ringed in red while the channel is live.
    private func showAvatar(_ url: URL?, live: Bool, selected: Bool) {
        avatar.layer.borderColor = live ? (selected ? UIColor.white : Theme.liveDot).cgColor : UIColor.clear.cgColor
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

    func show(_ title: String, symbol: String?, avatar url: URL?, live: Bool, count: Int, alert: Bool, selected: Bool, tint: UIColor? = nil) {
        let accent = tint ?? Theme.accent
        showAvatar(url, live: live, selected: selected)
        if titleLabel.text != title { titleLabel.text = title }
        if symbol != shownSymbol {
            shownSymbol = symbol
            icon.image = symbol.flatMap { UIImage(systemName: $0) }
            icon.isHidden = symbol == nil
        }
        let onAccent = tint.map(ChatStyleControls.onColor) ?? .white
        titleLabel.textColor = selected ? onAccent : Theme.primaryText
        icon.tintColor = selected ? onAccent : accent
        contentView.backgroundColor = selected ? accent : Theme.surfaceElevated
        contentView.layer.borderColor = accent.cgColor
        contentView.layer.borderWidth = tint != nil && !selected ? 1.5 : 0
        if badge.isHidden != (count == 0) { badge.isHidden = count == 0 }
        let badgeText = Self.badgeText(count)
        if badge.text != badgeText { badge.text = badgeText }
        badge.backgroundColor = alert ? accent : Theme.secondaryText.withAlphaComponent(0.25)
        badge.textColor = alert ? onAccent : Theme.primaryText
        if selected, alert { badge.backgroundColor = onAccent; badge.textColor = accent }
        accessibilityLabel = live ? String(localized: "\(title), live") : title
        accessibilityValue = count > 0 ? String(localized: "\(count) unread") : nil
        accessibilityTraits = selected ? [.button, .selected] : .button
    }
}

/// A count in a capsule, padded so a one-digit count reads as a circle and longer ones grow.
final class BadgeLabel: UILabel {
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 10, height: size.height)
    }
}

/// The capsule at the top of a chat wearing today's look: its name and "Keep It", which opens the chat's style sheet.
final class ChatStyleWornPill: UIControl {
    private let label = UILabel()
    private let icon = UIImageView(image: UIImage(systemName: "sparkles"))
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))

    override init(frame: CGRect) {
        super.init(frame: frame)
        blur.isUserInteractionEnabled = false
        blur.clipsToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blur)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        label.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        label.adjustsFontForContentSizeCategory = true
        label.maximumContentSizeCategory = .extraExtraLarge
        label.textColor = Theme.primaryText
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.spacing = 6
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = String(localized: "Opens this chat's style.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        blur.layer.cornerRadius = bounds.height / 2
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }

    func show(_ style: ChatStyle?) {
        isHidden = style == nil
        guard let style else { return }
        icon.tintColor = style.accent?.uiColor ?? Theme.accent
        label.text = String(localized: "\(style.title) · Keep It")
        accessibilityLabel = String(localized: "Wearing \(style.title) today. Keep it.")
    }
}
