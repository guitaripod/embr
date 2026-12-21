import UIKit
import EmbrCore

/// A channel in search results: its picture ringed in red while it is live, the name with what was typed in bold, a
/// LIVE tag with the category (or the category it last streamed) and who is watching for how long, and the stream's
/// title, so the result says whether it is worth opening.
@MainActor
final class SearchChannelCell: UICollectionViewListCell {
    private let avatar = UIImageView()
    private let ring = UIView()
    private let nameLabel = UILabel()
    private let liveTag = PaddedTagLabel()
    private let categoryLabel = UILabel()
    private let statsLabel = UILabel()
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

    /// `query` is drawn in bold where the name answers it; a live channel's stream adds who is watching and for how
    /// long. `avatarURL` stands in for a channel that came from somewhere other than Twitch's search.
    func configure(with result: RankedChannel, query: String, alignsWithMargins: Bool, avatarURL: URL? = nil) {
        let channel = result.channel
        currentID = channel.id
        let name = channel.broadcasterName.isEmpty ? channel.broadcasterLogin : channel.broadcasterName
        nameLabel.attributedText = Self.highlighted(name, query: query, font: Self.nameFont(traitCollection))
        let live = result.isLive
        liveTag.isHidden = !live
        ring.layer.borderColor = live ? Theme.liveDot.cgColor : UIColor.clear.cgColor
        let game = result.stream?.gameName ?? channel.gameName
        categoryLabel.text = game.isEmpty ? (live ? nil : String(localized: "Offline")) : game
        categoryLabel.isHidden = categoryLabel.text == nil
        statsLabel.text = result.stream.map(Self.stats)
        statsLabel.isHidden = statsLabel.text == nil
        let title = result.stream?.title ?? channel.title
        titleLabel.text = title
        titleLabel.isHidden = title.isEmpty
        titleLabel.textColor = live ? Theme.secondaryText : Theme.secondaryText.withAlphaComponent(0.75)
        applyBackground(alignsWithMargins: alignsWithMargins)
        accessories = [.disclosureIndicator()]
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = [
            name,
            live ? String(localized: "live") : String(localized: "offline"),
            game.isEmpty ? nil : game,
            result.stream.map { String(localized: "\($0.viewerCount) viewers") },
            title.isEmpty ? nil : title,
        ].compactMap { $0 }.joined(separator: ", ")
        loadAvatar(id: channel.id, url: avatarURL ?? channel.thumbnailURL.flatMap(URL.init(string:)))
    }

    private static func nameFont(_ traits: UITraitCollection) -> UIFont {
        UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold), compatibleWith: traits)
    }

    /// "1.2K · 3h 05m": who is watching and how long the stream has run.
    private static func stats(_ stream: LiveStream) -> String {
        let viewers = ViewerFormat.string(stream.viewerCount)
        let elapsed = max(0, Int(Date().timeIntervalSince(stream.startedAt)))
        let hours = elapsed / 3600
        let minutes = (elapsed % 3600) / 60
        let uptime = hours > 0 ? String(localized: "\(hours)h \(minutes)m") : String(localized: "\(minutes)m")
        return "\(viewers) · \(uptime)"
    }

    /// `text` with the words `query` begins set in the font's heavier weight and the rest in its regular one, the way
    /// a search answers what was typed.
    static func highlighted(_ text: String, query: String, font: UIFont) -> NSAttributedString {
        let regular = UIFont.systemFont(ofSize: font.pointSize, weight: .regular)
        let result = NSMutableAttributedString(string: text, attributes: [.font: regular, .foregroundColor: Theme.primaryText])
        let ranges = SearchText.highlights(of: query, in: text)
        guard !ranges.isEmpty else {
            result.addAttribute(.font, value: font, range: NSRange(location: 0, length: result.length))
            return result
        }
        for range in ranges {
            result.addAttribute(.font, value: font, range: NSRange(range, in: text))
        }
        return result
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

    private func loadAvatar(id: String, url: URL?) {
        guard let url else { return }
        let scale = traitCollection.displayScale
        if let cached = images.cachedAvatar(for: url, side: Self.avatarSide, scale: scale) {
            avatar.image = cached
            return
        }
        imageTask?.cancel()
        imageTask = Task { [weak self] in
            let image = await self?.images.avatarImage(for: url, side: Self.avatarSide, scale: scale)
            guard let self, !Task.isCancelled, self.currentID == id else { return }
            self.avatar.reveal(image)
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

        nameLabel.font = Self.nameFont(traitCollection)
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

        categoryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statsLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
        statsLabel.adjustsFontForContentSizeCategory = true
        statsLabel.textColor = Theme.secondaryText
        statsLabel.setContentHuggingPriority(.required, for: .horizontal)
        statsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 1

        let meta = UIStackView(arrangedSubviews: [liveTag, categoryLabel, statsLabel])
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
