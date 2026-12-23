import UIKit
import EmbrCore

/// The middle of a chatter's card: how much they talk in this channel, over how many days and since when, the emotes
/// they reach for and who they talk to, from what this chat saw and, where IVR logs the channel, what it logged.
@MainActor
final class ChatterInsightView: UIView {
    private let tiles = UIStackView()
    private let emotesTitle = UILabel()
    private let emotes = UIStackView()
    private let partnersLabel = UILabel()
    private let images: ImageLoading
    private var emoteTask: Task<Void, Never>?

    init(images: ImageLoading) {
        self.images = images
        super.init(frame: .zero)
        tiles.axis = .horizontal
        tiles.distribution = .fillEqually
        tiles.spacing = 8
        emotesTitle.text = String(localized: "Favorite emotes")
        Self.styleCaption(emotesTitle)
        emotes.axis = .horizontal
        emotes.spacing = 12
        emotes.alignment = .center
        Self.styleCaption(partnersLabel)
        partnersLabel.numberOfLines = 2
        let emoteRow = UIStackView(arrangedSubviews: [emotes, UIView()])
        emoteRow.axis = .horizontal
        let stack = UIStackView(arrangedSubviews: [tiles, emotesTitle, emoteRow, partnersLabel])
        stack.axis = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(14, after: tiles)
        stack.setCustomSpacing(14, after: emoteRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { emoteTask?.cancel() }

    /// Shows what the messages say; nothing at all for someone with no messages. `since` is when the chatter was first
    /// logged here, which can be older than the messages read; `partial` says the count is a floor.
    func show(_ insight: ChatterInsight, since: Date?, partial: Bool, catalog: EmoteCatalog, accent: UIColor) {
        isHidden = insight.messageCount == 0
        guard insight.messageCount > 0 else { return }
        tiles.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let count = insight.messageCount.formatted() + (partial ? "+" : "")
        tiles.addArrangedSubview(Self.tile(value: count, caption: String(localized: "Messages"), accent: accent))
        tiles.addArrangedSubview(Self.tile(value: insight.activeDays.formatted(), caption: String(localized: "Days chatting"), accent: accent))
        if let first = [since, insight.first].compactMap({ $0 }).min() {
            tiles.addArrangedSubview(Self.tile(
                value: first.formatted(.dateTime.month(.abbreviated).year()),
                caption: String(localized: "First seen"),
                accent: accent
            ))
        }
        showEmotes(Array(insight.topEmotes.prefix(5)), catalog: catalog)
        if insight.partners.isEmpty {
            partnersLabel.isHidden = true
        } else {
            let names = insight.partners.map { "@" + $0.displayName }.formatted(.list(type: .and))
            partnersLabel.text = String(localized: "Talks most with \(names)")
            partnersLabel.isHidden = false
        }
    }

    private func showEmotes(_ uses: [ChatterInsight.EmoteUse], catalog: EmoteCatalog) {
        emotes.arrangedSubviews.forEach { $0.removeFromSuperview() }
        emoteTask?.cancel()
        let resolved: [(ChatterInsight.EmoteUse, URL)] = uses.compactMap { use in
            let emote = use.twitchEmote.map(EmoteCDN.twitchEmote(from:)) ?? catalog.lookup(use.name)
            return emote?.images.url(preferring: .x2).map { (use, $0) }
        }
        emotesTitle.isHidden = resolved.isEmpty
        emotes.superview?.isHidden = resolved.isEmpty
        var views: [UIImageView] = []
        for (use, _) in resolved {
            let image = UIImageView()
            image.contentMode = .scaleAspectFit
            image.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                image.widthAnchor.constraint(equalToConstant: 28),
                image.heightAnchor.constraint(equalToConstant: 28),
            ])
            let count = UILabel()
            count.text = "×\(use.count)"
            Self.styleCaption(count)
            let pair = UIStackView(arrangedSubviews: [image, count])
            pair.axis = .horizontal
            pair.spacing = 3
            pair.alignment = .center
            pair.isAccessibilityElement = true
            pair.accessibilityLabel = String(localized: "\(use.name), \(use.count) messages")
            emotes.addArrangedSubview(pair)
            views.append(image)
        }
        let scale = traitCollection.displayScale
        emoteTask = Task { [images] in
            for (view, (_, url)) in zip(views, resolved) {
                let image = await images.image(for: url, targetScale: scale)
                guard !Task.isCancelled else { return }
                view.image = image
            }
        }
    }

    private static func tile(value: String, caption: String, accent: UIColor) -> UIView {
        let number = UILabel()
        number.text = value
        number.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        number.adjustsFontForContentSizeCategory = true
        number.textColor = accent
        number.adjustsFontSizeToFitWidth = true
        number.minimumScaleFactor = 0.6
        let label = UILabel()
        label.text = caption
        styleCaption(label)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        let stack = UIStackView(arrangedSubviews: [number, label])
        stack.axis = .vertical
        stack.spacing = 1
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        stack.backgroundColor = Theme.surface
        stack.layer.cornerRadius = 12
        stack.layer.cornerCurve = .continuous
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = "\(value) \(caption)"
        return stack
    }

    private static func styleCaption(_ label: UILabel) {
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.secondaryText
    }
}
