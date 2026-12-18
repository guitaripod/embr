import UIKit
import EmbrCore

/// A channel in search results: its picture ringed in red while it is live, the name, a LIVE tag with the category
/// (or the category it last streamed), and the stream's title, so the result says whether it is worth opening.
@MainActor
final class SearchChannelCell: UICollectionViewListCell {
    private let avatar = UIImageView()
    private let ring = UIView()
    private let nameLabel = UILabel()
    private let liveTag = PaddedTagLabel()
    private let categoryLabel = UILabel()
    private let titleLabel = UILabel()
    private let images: ImageLoading = AppContainer.shared.images
    private var imageTask: Task<Void, Never>?
    private var currentID: String?
    private static let avatarSide: CGFloat = 44

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        imageTask = nil
        currentID = nil
        avatar.image = nil
    }

    func configure(with channel: ChannelInfo, alignsWithMargins: Bool) {
        currentID = channel.id
        nameLabel.text = channel.broadcasterName.isEmpty ? channel.broadcasterLogin : channel.broadcasterName
        liveTag.isHidden = !channel.isLive
        ring.layer.borderColor = channel.isLive ? Theme.liveDot.cgColor : UIColor.clear.cgColor
        categoryLabel.text = channel.gameName.isEmpty ? (channel.isLive ? nil : String(localized: "Offline")) : channel.gameName
        categoryLabel.isHidden = categoryLabel.text == nil
        titleLabel.text = channel.title
        titleLabel.isHidden = channel.title.isEmpty
        titleLabel.textColor = channel.isLive ? Theme.secondaryText : Theme.secondaryText.withAlphaComponent(0.75)
        applyBackground(alignsWithMargins: alignsWithMargins)
        accessories = [.disclosureIndicator()]
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = [
            nameLabel.text,
            channel.isLive ? String(localized: "live") : String(localized: "offline"),
            channel.gameName.isEmpty ? nil : channel.gameName,
            channel.title.isEmpty ? nil : channel.title,
        ].compactMap { $0 }.joined(separator: ", ")
        loadAvatar(channel)
    }

    private func applyBackground(alignsWithMargins: Bool) {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .clear
        if alignsWithMargins {
            background.cornerRadius = 10
            background.backgroundInsets = NSDirectionalEdgeInsets(top: 0, leading: -8, bottom: 0, trailing: -8)
        }
        backgroundConfiguration = background
        contentView.directionalLayoutMargins.leading = alignsWithMargins ? 0 : 16
    }

    private func loadAvatar(_ channel: ChannelInfo) {
        guard let text = channel.thumbnailURL, let url = URL(string: text) else { return }
        let scale = traitCollection.displayScale
        if let cached = images.cachedAvatar(for: url, side: Self.avatarSide, scale: scale) {
            avatar.image = cached
            return
        }
        let target = channel.id
        imageTask?.cancel()
        imageTask = Task { [weak self] in
            let image = await self?.images.avatarImage(for: url, side: Self.avatarSide, scale: scale)
            guard let self, !Task.isCancelled, self.currentID == target else { return }
            self.avatar.image = image
        }
    }

    private func setUp() {
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.backgroundColor = Theme.surface
        avatar.layer.cornerRadius = Self.avatarSide / 2
        avatar.translatesAutoresizingMaskIntoConstraints = false
        ring.layer.borderWidth = 2
        ring.layer.cornerRadius = (Self.avatarSide + 6) / 2
        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.addSubview(avatar)

        nameLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = Theme.primaryText
        nameLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        liveTag.text = String(localized: "LIVE")
        liveTag.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 10, weight: .heavy))
        liveTag.adjustsFontForContentSizeCategory = true
        liveTag.textColor = .white
        liveTag.backgroundColor = Theme.liveDot
        liveTag.setContentHuggingPriority(.required, for: .horizontal)
        liveTag.setContentCompressionResistancePriority(.required, for: .horizontal)

        categoryLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .medium))
        categoryLabel.adjustsFontForContentSizeCategory = true
        categoryLabel.textColor = Theme.accent

        titleLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 1

        let meta = UIStackView(arrangedSubviews: [liveTag, categoryLabel])
        meta.axis = .horizontal
        meta.alignment = .center
        meta.spacing = 6
        let labels = UIStackView(arrangedSubviews: [nameLabel, meta, titleLabel])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [ring, labels])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)

        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            ring.widthAnchor.constraint(equalToConstant: Self.avatarSide + 6),
            ring.heightAnchor.constraint(equalToConstant: Self.avatarSide + 6),
            avatar.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
            avatar.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: Self.avatarSide),
            avatar.heightAnchor.constraint(equalToConstant: Self.avatarSide),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
        ])
        separatorLayoutGuide.leadingAnchor.constraint(equalTo: labels.leadingAnchor).isActive = true
    }
}

/// A small capsule of text with room around it, for tags like LIVE.
@MainActor
final class PaddedTagLabel: UILabel {
    private let padding = UIEdgeInsets(top: 1.5, left: 5, bottom: 1.5, right: 5)

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 4
        layer.cornerCurve = .continuous
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: padding))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + padding.left + padding.right, height: size.height + padding.top + padding.bottom)
    }
}
