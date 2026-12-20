import UIKit
import EmbrCore

/// One person in the In Chat list: their picture, name and Twitch badges with when they last spoke, and under it what
/// they said last beside a strip of what stands out about them (messages, sub months, bits, Founding Member, first
/// time here).
@MainActor
final class ChatterCell: UICollectionViewListCell {
    struct Model {
        let name: String
        let nameColor: UIColor
        let picture: UIImage
        let badges: [Badge]
        let when: String?
        let line: String
        let lineIsQuote: Bool
        let stats: NSAttributedString
    }

    static let pictureSide: CGFloat = 34
    private static let badgeSide: CGFloat = 16
    private static let maximumBadges = 4

    private let picture = UIImageView()
    private let nameLabel = UILabel()
    private let badgeStack = UIStackView()
    private let whenLabel = UILabel()
    private let lineLabel = UILabel()
    private let statsLabel = UILabel()
    private var badgeTasks: [Task<Void, Never>] = []
    private var images: ImageLoading = AppContainer.shared.images

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ model: Model, images: ImageLoading) {
        self.images = images
        picture.image = model.picture
        nameLabel.text = model.name
        nameLabel.textColor = model.nameColor
        whenLabel.text = model.when
        whenLabel.isHidden = model.when == nil
        lineLabel.text = model.lineIsQuote ? "“\(model.line)”" : model.line
        lineLabel.textColor = model.lineIsQuote ? Theme.primaryText.withAlphaComponent(0.78) : Theme.secondaryText
        statsLabel.attributedText = model.stats
        statsLabel.isHidden = model.stats.length == 0
        configureBadges(Array(model.badges.prefix(Self.maximumBadges)))
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        badgeTasks.forEach { $0.cancel() }
        badgeTasks.removeAll()
    }

    private func configureBadges(_ badges: [Badge]) {
        badgeTasks.forEach { $0.cancel() }
        badgeTasks.removeAll()
        let views = badgeStack.arrangedSubviews.compactMap { $0 as? UIImageView }
        for (index, view) in views.enumerated() {
            guard index < badges.count else {
                view.isHidden = true
                view.image = nil
                continue
            }
            let badge = badges[index]
            view.isHidden = false
            view.accessibilityLabel = badge.title
            if let url = badge.images.url(preferring: .x2), let cached = images.cachedImage(for: url) {
                view.image = cached
                continue
            }
            view.image = nil
            let images = self.images
            badgeTasks.append(Task { [weak view] in
                let image = await images.badgeImage(for: badge, scale: .x2)
                guard !Task.isCancelled, let view else { return }
                view.image = image
            })
        }
        badgeStack.isHidden = badges.isEmpty
    }

    private func setUp() {
        let side = Self.pictureSide
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerRadius = side / 2
        picture.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.setContentCompressionResistancePriority(.defaultHigh - 1, for: .horizontal)
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)

        badgeStack.axis = .horizontal
        badgeStack.spacing = 3
        badgeStack.alignment = .center
        badgeStack.setContentHuggingPriority(.required, for: .horizontal)
        badgeStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        for _ in 0..<Self.maximumBadges {
            let view = UIImageView()
            view.contentMode = .scaleAspectFit
            view.isAccessibilityElement = false
            view.widthAnchor.constraint(equalToConstant: Self.badgeSide).isActive = true
            view.heightAnchor.constraint(equalToConstant: Self.badgeSide).isActive = true
            badgeStack.addArrangedSubview(view)
        }

        whenLabel.font = UIFont.monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .medium)
        whenLabel.textColor = Theme.secondaryText
        whenLabel.setContentHuggingPriority(.required, for: .horizontal)
        whenLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        lineLabel.font = .preferredFont(forTextStyle: .footnote)
        lineLabel.adjustsFontForContentSizeCategory = true
        lineLabel.lineBreakMode = .byTruncatingTail
        lineLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        lineLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        statsLabel.setContentHuggingPriority(.required, for: .horizontal)
        statsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        let top = UIStackView(arrangedSubviews: [nameLabel, badgeStack, spacer, whenLabel])
        top.spacing = 6
        top.alignment = .center
        let bottom = UIStackView(arrangedSubviews: [lineLabel, statsLabel])
        bottom.spacing = 8
        bottom.alignment = .firstBaseline
        let text = UIStackView(arrangedSubviews: [top, bottom])
        text.axis = .vertical
        text.spacing = 2
        text.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(picture)
        contentView.addSubview(text)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            picture.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            picture.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            picture.widthAnchor.constraint(equalToConstant: side),
            picture.heightAnchor.constraint(equalToConstant: side),
            text.leadingAnchor.constraint(equalTo: picture.trailingAnchor, constant: 10),
            text.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            text.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
            text.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -7),
            separatorLayoutGuide.leadingAnchor.constraint(equalTo: text.leadingAnchor),
        ])
        isAccessibilityElement = true
    }
}
