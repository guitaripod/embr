import UIKit
import EmbrCore

@MainActor
final class RecentChannelCell: UICollectionViewCell {
    static let reuseID = "RecentChannelCell"

    private let avatar = UIImageView()
    private let nameLabel = UILabel()

    private let images: ImageLoading
    private var imageTask: Task<Void, Never>?
    private var currentID: String?

    override init(frame: CGRect) {
        self.images = AppContainer.shared.images
        super.init(frame: frame)
        setUp()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, SupporterThemeTrait.self]) { (cell: RecentChannelCell, _) in
            cell.avatar.layer.borderColor = Theme.surfaceElevated.resolvedColor(with: cell.traitCollection).cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        PressFeedback.reset(contentView)
        imageTask?.cancel()
        imageTask = nil
        currentID = nil
        avatar.image = nil
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            PressFeedback.apply(isHighlighted, to: contentView, scale: 0.94)
        }
    }

    func configure(with channel: WatchedChannel, avatarURL: URL?) {
        currentID = channel.id
        nameLabel.text = channel.displayName
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = channel.displayName
        avatar.image = nil
        guard let url = avatarURL else { return }
        let scale = traitCollection.displayScale
        if let cached = images.cachedAvatar(for: url, side: 56, scale: scale) {
            avatar.image = cached
            return
        }
        let target = channel.id
        imageTask?.cancel()
        imageTask = Task { [weak self] in
            let image = await self?.images.avatarImage(for: url, side: 56, scale: scale)
            guard let self, !Task.isCancelled, self.currentID == target else { return }
            self.avatar.reveal(image)
        }
    }

    private func setUp() {
        contentView.backgroundColor = .clear
        avatar.hoverStyle = UIHoverStyle(effect: .lift, shape: .circle)

        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.backgroundColor = Theme.surface
        avatar.layer.cornerRadius = 28
        avatar.layer.borderWidth = 1
        avatar.layer.borderColor = Theme.surfaceElevated.resolvedColor(with: traitCollection).cgColor

        nameLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .medium))
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.maximumContentSizeCategory = .extraExtraExtraLarge
        nameLabel.textColor = Theme.secondaryText
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.adjustsFontSizeToFitWidth = true
        nameLabel.minimumScaleFactor = 0.75

        let stack = UIStackView(arrangedSubviews: [avatar, nameLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 56),
            avatar.heightAnchor.constraint(equalToConstant: 56),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            nameLabel.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -6)
        ])
    }
}

@MainActor
final class SectionHeaderView: UICollectionReusableView {
    static let elementKind = "section-header"
    static let reuseID = "SectionHeaderView"

    /// Larger with the reader's letters, up to what a heading of its height holds.
    static var font: UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .semibold), maximumPointSize: 20)
    }

    private let label = UILabel()
    private var leadingConstraint: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = Self.font
        label.adjustsFontForContentSizeCategory = true
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        label.textColor = Theme.secondaryText
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        leadingConstraint = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        NSLayoutConstraint.activate([
            leadingConstraint,
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Over an iPad grid the header already sits on the layout margins with the cards; phone
    /// lists indent it to line up with their rows.
    func configure(title: String, alignsWithMargins: Bool = false) {
        label.text = title
        leadingConstraint.constant = alignsWithMargins ? 0 : 14
    }
}
