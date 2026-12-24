import UIKit
import EmbrCore

/// What a card in the Library shows: the picture, a corner tag, the length or what is left, how far the viewer got,
/// and two lines under the picture.
struct LibraryCardModel: Hashable {
    var thumbnail: URL?
    var title: String
    var meta: String
    var badge: String
    var tag: String?
    var progress: Double?
    var spokenLabel: String
}

/// A clip or a past broadcast as a card: the picture across the full width with its length in the corner and, for a
/// video left part way through, a bar along its foot showing how far the viewer got.
@MainActor
final class LibraryMediaCell: UICollectionViewCell {
    private let thumbnail = UIImageView()
    private let badge = PaddedBadge()
    private let cornerTag = PaddedBadge()
    private let track = UIView()
    private let fill = UIView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let images = AppContainer.shared.images
    private var imageTask: Task<Void, Never>?
    private var fillWidth: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            PressFeedback.apply(isHighlighted, to: contentView)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        thumbnail.image = nil
        PressFeedback.reset(contentView)
    }

    func configure(_ model: LibraryCardModel) {
        titleLabel.text = model.title
        metaLabel.text = model.meta
        badge.text = model.badge
        badge.isHidden = model.badge.isEmpty
        cornerTag.text = model.tag
        cornerTag.isHidden = model.tag == nil
        track.isHidden = model.progress == nil
        setProgress(model.progress ?? 0)
        accessibilityLabel = model.spokenLabel
        loadThumbnail(model.thumbnail)
    }

    private func setProgress(_ fraction: Double) {
        fillWidth?.isActive = false
        fillWidth = fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: CGFloat(max(0.02, min(fraction, 1))))
        fillWidth?.isActive = true
    }

    private func loadThumbnail(_ url: URL?) {
        imageTask?.cancel()
        thumbnail.image = nil
        guard let url else { return }
        if let cached = images.cachedImage(for: url) {
            thumbnail.image = cached
            return
        }
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 2
        imageTask = Task { [weak self] in
            let image = await self?.images.image(for: url, targetScale: scale)
            guard !Task.isCancelled else { return }
            self?.thumbnail.reveal(image)
        }
    }

    private func setUp() {
        hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: 14))
        isAccessibilityElement = true
        accessibilityTraits = .button

        thumbnail.contentMode = .scaleAspectFill
        thumbnail.clipsToBounds = true
        thumbnail.backgroundColor = Theme.surface
        thumbnail.layer.cornerRadius = 12
        thumbnail.layer.cornerCurve = .continuous

        cornerTag.backgroundColor = Theme.accent
        cornerTag.textColor = Theme.onAccent
        cornerTag.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 10, weight: .heavy), maximumPointSize: 15)

        track.backgroundColor = UIColor.white.withAlphaComponent(0.35)
        fill.backgroundColor = Theme.accent
        track.addSubview(fill)

        titleLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .semibold), maximumPointSize: 22)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.primaryText
        titleLabel.numberOfLines = 2

        metaLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .regular), maximumPointSize: 18)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = Theme.secondaryText
        metaLabel.numberOfLines = 2
        metaLabel.adjustsFontSizeToFitWidth = true
        metaLabel.minimumScaleFactor = 0.8

        let text = UIStackView(arrangedSubviews: [titleLabel, metaLabel])
        text.axis = .vertical
        text.spacing = 2

        [thumbnail, text].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }
        [badge, cornerTag, track].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            thumbnail.addSubview($0)
        }
        fill.translatesAutoresizingMaskIntoConstraints = false
        let textBottom = text.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2)
        textBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            thumbnail.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            thumbnail.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            thumbnail.heightAnchor.constraint(equalTo: thumbnail.widthAnchor, multiplier: 9.0 / 16.0),
            badge.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: -6),
            badge.bottomAnchor.constraint(equalTo: track.topAnchor, constant: -6),
            cornerTag.leadingAnchor.constraint(equalTo: thumbnail.leadingAnchor, constant: 6),
            cornerTag.topAnchor.constraint(equalTo: thumbnail.topAnchor, constant: 6),
            track.leadingAnchor.constraint(equalTo: thumbnail.leadingAnchor),
            track.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor),
            track.bottomAnchor.constraint(equalTo: thumbnail.bottomAnchor),
            track.heightAnchor.constraint(equalToConstant: 4),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            text.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 8),
            text.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            text.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            textBottom,
        ])
    }
}

/// A channel to narrow the saved clips to, with how many it has; the chosen one is filled with the accent.
@MainActor
final class LibraryChipCell: UICollectionViewCell {
    private let label = UILabel()
    private let background = LibraryCapsuleView()
    private var chosen = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        background.layer.cornerCurve = .continuous
        background.layer.borderWidth = 1
        label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .semibold), maximumPointSize: 22)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        [background, label].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: contentView.topAnchor),
            background.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: LibraryChipCell, _) in cell.applyLook() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, count: Int, chosen: Bool) {
        self.chosen = chosen
        let text = NSMutableAttributedString(string: title)
        text.append(NSAttributedString(string: "  \(count)", attributes: [.foregroundColor: chosen ? Theme.onAccent.withAlphaComponent(0.75) : Theme.secondaryText]))
        label.attributedText = text
        accessibilityLabel = String(localized: "\(title), \(count) clips", comment: "Library channel filter, spoken")
        accessibilityTraits = chosen ? [.button, .selected] : .button
        applyLook()
    }

    private func applyLook() {
        background.backgroundColor = chosen ? Theme.accent : Theme.surface
        background.layer.borderColor = (chosen ? Theme.accent : UIColor.separator).resolvedColor(with: traitCollection).cgColor
        label.textColor = chosen ? Theme.onAccent : Theme.primaryText
    }
}

/// A view rounded into a capsule at whatever height it is laid out to, since its own layout is the first moment its
/// height is known.
@MainActor
final class LibraryCapsuleView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

/// A shelf's title in the Library, larger than a list's section header since each shelf is a place of its own, with
/// how many it holds and the shelf's own buttons at its end.
@MainActor
final class LibraryHeaderView: UICollectionReusableView {
    static let elementKind = "library-header"

    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let buttons = UIStackView()
    /// The shelf's main action with its words and how wide it is with them.
    private var pill: (button: UIButton, words: String, width: CGFloat)?
    private var leading: NSLayoutConstraint!
    private var trailing: NSLayoutConstraint!

    private static let spacing: CGFloat = 8
    private static let buttonSpacing: CGFloat = 6
    private static let buttonWidth: CGFloat = 36

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold), maximumPointSize: 30)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.primaryText
        titleLabel.accessibilityTraits = .header
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        countLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .semibold), maximumPointSize: 26)
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = Theme.secondaryText
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        buttons.axis = .horizontal
        buttons.spacing = Self.buttonSpacing
        buttons.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [titleLabel, countLabel, UIView(), buttons])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Self.spacing
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        leading = row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
        trailing = row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            leading,
            trailing,
            row.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (header: LibraryHeaderView, _) in header.measurePill() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        fitPill()
        super.layoutSubviews()
    }

    /// The shelf's name keeps its words, and its main action gives up its own where a narrow screen has no room for both: its
    /// symbol says the same. "Gesicherte Clips" and three buttons are wider than the smallest iPhone.
    private func fitPill() {
        guard let pill else { return }
        let texts = [titleLabel, countLabel].filter { !$0.isHidden }.map { $0.intrinsicContentSize.width + Self.spacing }
        let others = CGFloat(buttons.arrangedSubviews.count - 1) * (Self.buttonWidth + Self.buttonSpacing)
        let wanted = texts.reduce(0, +) + Self.spacing + others + pill.width
        let words = wanted <= bounds.width - leading.constant + trailing.constant ? pill.words : nil
        if pill.button.configuration?.title != words { pill.button.configuration?.title = words }
    }

    private func measurePill() {
        guard let pill else { return }
        pill.button.configuration?.title = pill.words
        self.pill?.width = pill.button.intrinsicContentSize.width
        setNeedsLayout()
    }

    func configure(title: String, count: Int?, buttons items: [UIButton], alignsWithMargins: Bool) {
        titleLabel.text = title
        countLabel.text = count.map { String($0) }
        countLabel.isHidden = count == nil
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        items.forEach(buttons.addArrangedSubview)
        pill = items.lazy.compactMap { button in button.configuration?.title.map { (button, $0, 0) } }.first
        measurePill()
        leading.constant = alignsWithMargins ? 0 : 16
        trailing.constant = alignsWithMargins ? 0 : -12
    }

    /// A small round button for a shelf's header: an action, or a menu when one is given.
    static func button(symbol: String, label: String, menu: UIMenu? = nil, action: (() -> Void)? = nil) -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .medium))
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = Theme.accent
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 9, bottom: 7, trailing: 9)
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = label
        button.isPointerInteractionEnabled = true
        if let menu {
            button.menu = menu
            button.showsMenuAsPrimaryAction = true
        } else if let action {
            button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        }
        NSLayoutConstraint.activate([button.widthAnchor.constraint(greaterThanOrEqualToConstant: buttonWidth), button.heightAnchor.constraint(greaterThanOrEqualToConstant: 34)])
        return button
    }

    /// A capsule with a title, for the shelf's main action such as Play All.
    static func pill(title: String, symbol: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small))
        configuration.imagePadding = 5
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = Theme.accent
        configuration.baseForegroundColor = Theme.onAccent
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 13)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .semibold), maximumPointSize: 22)
            return attributes
        }
        let button = UIButton(configuration: configuration)
        button.isPointerInteractionEnabled = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        NSLayoutConstraint.activate([button.widthAnchor.constraint(greaterThanOrEqualToConstant: buttonWidth), button.heightAnchor.constraint(greaterThanOrEqualToConstant: 34)])
        return button
    }
}
