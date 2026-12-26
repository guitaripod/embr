import UIKit
import EmbrCore

/// One chat in the Chats tab, with a slim header naming it when several are side by side.
@MainActor
final class ChatColumnView: UIView {
    var onClose: (() -> Void)?
    var onWatch: (() -> Void)?
    var onStyle: (() -> Void)?

    /// This chat's own page, from its header to its foot, where several stand side by side.
    private let page = ChatBackdropView()
    private let header = UIView()
    private let titleLabel = UILabel()
    private let body = UIView()
    private var headerHeight: NSLayoutConstraint!
    private let wornPill = ChatStyleWornPill()

    override init(frame: CGRect) {
        super.init(frame: frame)
        page.frame = bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(page)
        clipsToBounds = true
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
            row.leadingAnchor.constraint(equalTo: header.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: header.safeAreaLayoutGuide.trailingAnchor, constant: -6),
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

    /// Lets the tab's own page show through, where this chat alone fills it, or lays its own under it.
    func setStandsOnPage(_ stands: Bool) {
        page.isHidden = stands
    }

    /// Puts the column in its chat's style: its page, and its header's letters and buttons on it.
    func applyStyle(_ style: ChatStyle?) {
        page.show(style, over: window == nil || page.isHidden ? 0 : 0.35)
        header.overrideUserInterfaceStyle = style?.interfaceStyle ?? .unspecified
    }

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
