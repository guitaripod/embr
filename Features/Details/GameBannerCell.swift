import UIKit
import EmbrCore

/// The head of a game's stream list: its art, cover and name with what is happening on Twitch, opening the game's page. The
/// words and the cover decide its height, never the art behind them, whose picture may be here already or come later.
@MainActor
final class GameBannerCell: UICollectionViewCell {
    private let backdrop = UIImageView()
    private let shade = CAGradientLayer()
    private let cover = UIImageView()
    private let name = UILabel()
    private let stats = UILabel()
    private let facts = UILabel()
    private let more = UILabel()
    private var shown: [ObjectIdentifier: URL] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = Theme.surface
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        backdrop.accessibilityIgnoresInvertColors = true
        backdrop.setContentCompressionResistancePriority(UILayoutPriority(1), for: .vertical)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(backdrop)
        shade.colors = [UIColor.black.withAlphaComponent(0.82).cgColor, UIColor.black.withAlphaComponent(0.45).cgColor, UIColor.black.withAlphaComponent(0.2).cgColor]
        shade.startPoint = CGPoint(x: 0, y: 0.5)
        shade.endPoint = CGPoint(x: 1, y: 0.5)
        backdrop.layer.addSublayer(shade)

        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.layer.cornerRadius = 8
        cover.layer.cornerCurve = .continuous
        cover.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        cover.accessibilityIgnoresInvertColors = true
        cover.translatesAutoresizingMaskIntoConstraints = false

        name.font = DetailStyle.font(.title2, size: 21, weight: .heavy)
        name.adjustsFontForContentSizeCategory = true
        name.textColor = .white
        name.numberOfLines = 2
        stats.font = DetailStyle.font(.subheadline, size: 14, weight: .semibold)
        stats.adjustsFontForContentSizeCategory = true
        stats.textColor = .white
        stats.numberOfLines = 2
        facts.font = DetailStyle.font(.footnote, size: 13, weight: .medium)
        facts.adjustsFontForContentSizeCategory = true
        facts.textColor = UIColor.white.withAlphaComponent(0.8)
        facts.numberOfLines = 2
        more.font = DetailStyle.font(.footnote, size: 13, weight: .bold)
        more.adjustsFontForContentSizeCategory = true
        more.textColor = .white
        more.text = String(localized: "About this game") + " ›"

        let text = UIStackView(arrangedSubviews: [name, stats, facts, more])
        text.axis = .vertical
        text.spacing = 4
        text.setCustomSpacing(8, after: facts)
        text.alignment = .leading
        let row = UIStackView(arrangedSubviews: [cover, text])
        row.spacing = 14
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: contentView.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -14),
            cover.widthAnchor.constraint(equalToConstant: 78),
            cover.heightAnchor.constraint(equalToConstant: 104),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The shade follows the picture, which has its size only once the cell's content is laid out too.
    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layoutIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = backdrop.bounds
        CATransaction.commit()
    }

    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.15) { self.contentView.alpha = self.isHighlighted ? 0.75 : 1 } }
    }

    func configure(with data: GamePageData, images: ImageLoading = AppContainer.shared.images) {
        name.text = data.name
        var live: [String] = []
        let viewers = data.twitch?.viewers ?? data.liveStreams.reduce(0) { $0 + $1.viewerCount }
        if viewers > 0 { live.append(Counted.watching(viewers)) }
        if let channels = data.twitch?.channels, channels > 0 { live.append(Counted.channels(channels)) }
        stats.text = live.dotted
        stats.isHidden = live.isEmpty
        var lines: [String] = []
        if let critic = data.igdb?.criticScore { lines.append("★ \(Int(critic.rounded()))") }
        if let genre = data.igdb?.genres.first { lines.append(genre) }
        if let year = data.igdb?.firstRelease { lines.append(year.formatted(.dateTime.year())) }
        if let developer = data.igdb?.developers.first { lines.append(developer) }
        facts.text = lines.dotted
        facts.isHidden = lines.isEmpty
        accessibilityLabel = [data.name, stats.text, facts.text, String(localized: "About this game")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")

        let coverURL = data.igdb?.coverImageID.flatMap { IGDBGameDetail.imageURL($0, size: "cover_big") }
            ?? (data.category.boxArtURLTemplate.isEmpty
                ? URL(string: "https://static-cdn.jtvnw.net/ttv-boxart/\(data.category.id)-285x380.jpg")
                : data.category.boxArtURL(width: 285, height: 380))
        let backdropURL = data.igdb?.backdropImageID.flatMap { IGDBGameDetail.imageURL($0, size: "screenshot_big") }
            ?? data.liveStreams.first?.thumbnailURL(width: 640, height: 360)
        show(coverURL, in: cover, images: images)
        show(backdropURL, in: backdrop, images: images)
    }

    private func show(_ url: URL?, in view: UIImageView, images: ImageLoading) {
        let key = ObjectIdentifier(view)
        guard let url, shown[key] != url else { return }
        shown[key] = url
        if let cached = images.cachedImage(for: url) {
            view.image = cached
            return
        }
        let scale = traitCollection.displayScale
        Task { [weak self, weak view] in
            let image = await images.image(for: url, targetScale: scale)
            guard let view, let image, self?.shown[key] == url else { return }
            UIView.transition(with: view, duration: 0.25, options: .transitionCrossDissolve) { view.image = image }
        }
    }
}
