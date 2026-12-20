import UIKit
import EmbrCore

@MainActor
final class CategoryCell: UICollectionViewCell {
    static let reuseID = "CategoryCell"

    private let boxArt = UIImageView()
    private let nameLabel = UILabel()
    private let detailLabel = UILabel()
    private let badge = PaddedTagLabel()

    private let images: ImageLoading
    private var imageTask: Task<Void, Never>?
    private var currentCategoryID: String?

    override init(frame: CGRect) {
        self.images = AppContainer.shared.images
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateConfiguration(using state: UICellConfigurationState) {
        var background = UIBackgroundConfiguration.listCell().updated(for: state)
        background.backgroundColor = .clear
        backgroundConfiguration = background
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(withDuration: 0.18, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.95, y: 0.95) : .identity
                self.alpha = self.isHighlighted ? 0.88 : 1
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        imageTask = nil
        currentCategoryID = nil
        boxArt.image = nil
        detailLabel.text = nil
        detailLabel.isHidden = true
        badge.isHidden = true
    }

    /// The category's name, set under the box art in up to two lines. The phone grid reads it to
    /// make room for both, at the reader's text size up to the largest standard one: past that a
    /// name like "Tidebreaker" no longer fits a tile's width and breaks inside the word.
    static func nameFont(compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        let base = UIFont.systemFont(ofSize: 13, weight: .semibold)
        let metrics = UIFontMetrics(forTextStyle: .footnote)
        guard let traits else { return metrics.scaledFont(for: base) }
        let size = min(traits.preferredContentSizeCategory, nameSizeLimit)
        return metrics.scaledFont(for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
    }

    static let nameSizeLimit = UIContentSizeCategory.extraExtraExtraLarge

    static let nameSpacing: CGFloat = 6

    /// The line under the name that says who is watching, in the footnote style the phone grid makes room for.
    static func detailFont(compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        let base = UIFont.systemFont(ofSize: 12, weight: .medium)
        let metrics = UIFontMetrics(forTextStyle: .caption1)
        guard let traits else { return metrics.scaledFont(for: base) }
        let size = min(traits.preferredContentSizeCategory, nameSizeLimit)
        return metrics.scaledFont(for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
    }

    /// `detail` is a line under the name (where it ranks); `viewers` puts who is watching there instead, after a live
    /// dot; `badge` is a tag over the art's corner, tinted with `badgeColor`, for a category that is climbing, read by
    /// VoiceOver as `badgeAccessibility`.
    func configure(
        with category: GameCategory,
        detail: String? = nil,
        viewers: Int? = nil,
        badge badgeText: String? = nil,
        badgeColor: UIColor = Theme.accent,
        badgeAccessibility: String? = nil
    ) {
        currentCategoryID = category.id
        nameLabel.text = category.name
        var detail = detail
        if let viewers, viewers > 0 {
            let line = NSMutableAttributedString(string: "● ", attributes: [.foregroundColor: Theme.liveDot])
            line.append(NSAttributedString(string: ViewerFormat.string(viewers), attributes: [.foregroundColor: Theme.secondaryText]))
            detailLabel.attributedText = line
            detail = String(localized: "\(ViewerFormat.string(viewers)) watching")
        } else {
            detailLabel.text = detail
        }
        detailLabel.isHidden = detail == nil
        badge.text = badgeText
        badge.backgroundColor = badgeColor
        badge.isHidden = badgeText == nil
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = [category.name, badgeAccessibility ?? badgeText, detail].compactMap { $0 }.joined(separator: ", ")
        loadBoxArt(category)
    }

    private func loadBoxArt(_ category: GameCategory) {
        let scale = traitCollection.displayScale
        let points: CGFloat = traitCollection.horizontalSizeClass == .regular ? 210 : 144
        let width = Int(points * scale)
        let height = Int(points * 4 / 3 * scale)
        guard let url = category.boxArtURL(width: width, height: height) else { return }
        if let cached = images.cachedImage(for: url) {
            boxArt.image = cached
            return
        }
        let targetID = category.id
        imageTask?.cancel()
        imageTask = Task { [weak self] in
            let image = await self?.images.image(for: url, targetScale: scale)
            guard let self, !Task.isCancelled, self.currentCategoryID == targetID else { return }
            self.boxArt.image = image
        }
    }

    private func setUp() {
        contentView.backgroundColor = .clear
        hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: 10))

        boxArt.translatesAutoresizingMaskIntoConstraints = false
        boxArt.contentMode = .scaleAspectFill
        boxArt.clipsToBounds = true
        boxArt.backgroundColor = Theme.surface
        boxArt.layer.cornerRadius = 8
        boxArt.layer.cornerCurve = .continuous

        nameLabel.font = Self.nameFont()
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.maximumContentSizeCategory = Self.nameSizeLimit
        nameLabel.textColor = Theme.primaryText
        nameLabel.numberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        detailLabel.font = Self.detailFont()
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.maximumContentSizeCategory = Self.nameSizeLimit
        detailLabel.textColor = Theme.secondaryText
        detailLabel.numberOfLines = 1
        detailLabel.isHidden = true
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        badge.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .heavy))
        badge.adjustsFontForContentSizeCategory = true
        badge.maximumContentSizeCategory = .extraExtraLarge
        badge.textColor = .white
        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(boxArt)
        contentView.addSubview(nameLabel)
        contentView.addSubview(detailLabel)
        contentView.addSubview(badge)

        NSLayoutConstraint.activate([
            boxArt.topAnchor.constraint(equalTo: contentView.topAnchor),
            boxArt.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            boxArt.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            boxArt.heightAnchor.constraint(equalTo: boxArt.widthAnchor, multiplier: 4.0 / 3.0),

            nameLabel.topAnchor.constraint(equalTo: boxArt.bottomAnchor, constant: Self.nameSpacing),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            nameLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -Self.nameSpacing),

            detailLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 1),
            detailLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            detailLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -Self.nameSpacing),

            badge.topAnchor.constraint(equalTo: boxArt.topAnchor, constant: 6),
            badge.leadingAnchor.constraint(equalTo: boxArt.leadingAnchor, constant: 6),
            badge.trailingAnchor.constraint(lessThanOrEqualTo: boxArt.trailingAnchor, constant: -6),
        ])
    }
}
