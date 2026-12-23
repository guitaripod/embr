import UIKit
import EmbrCore

/// One item on the Activity timeline: who, what happened and when, and what it is about: a live stream's picture with
/// its audience, a highlight's or clip's picture with its length or views, the new emotes themselves, or a game's cover.
@MainActor
final class LiveAlertCell: UICollectionViewListCell {
    private let dot = UIView()
    private let avatar = UIImageView()
    private let headline = UILabel()
    private let titleLabel = UILabel()
    private let detail = UILabel()
    private let picture = UIImageView()
    private let livePill = UILabel()
    private let viewers = UILabel()
    private let pictureBox = UIView()
    private let emoteStrip = UIStackView()
    private let images: ImageLoading = AppContainer.shared.images
    private var avatarTask: Task<Void, Never>?
    private var pictureTask: Task<Void, Never>?
    private var currentID: String?
    private var emoteTasks: [Task<Void, Never>] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatarTask?.cancel()
        pictureTask?.cancel()
        currentID = nil
        avatar.image = nil
        picture.image = nil
        emoteTasks.forEach { $0.cancel() }
        emoteTasks = []
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        var background = UIBackgroundConfiguration.listCell().updated(for: state)
        background.backgroundColor = state.isHighlighted || state.isSelected ? Theme.surfaceElevated : .clear
        backgroundConfiguration = background
    }

    func configure(_ alert: LiveAlert, unread: Bool, live: LiveStream?, avatarURL: URL?, now: Date) {
        currentID = alert.id
        dot.alpha = unread ? 1 : 0
        dot.backgroundColor = NoticePalette.count
        headline.attributedText = Self.headline(alert)
        titleLabel.text = alert.title
        titleLabel.isHidden = alert.title.isEmpty || alert.kind == .emotes || alert.kind == .release
        detail.text = [Self.place(alert), Self.when(alert.at, now: now)].filter { !$0.isEmpty }.joined(separator: " · ")
        showEmotes(alert.kind == .emotes ? alert.extra.imageURLs : [])
        configurePicture(alert, live: live)
        avatar.layer.cornerRadius = alert.kind == .release ? 6 : 20
        if alert.kind == .release {
            avatar.image = nil
            loadAvatar(alert.extra.imageURLs.first.flatMap(URL.init(string:)), id: alert.id, cover: true)
        } else {
            avatar.image = ChatterAvatars.shared.letter(alert.displayName, color: Theme.accent, traits: traitCollection)
            loadAvatar(avatarURL, id: alert.id, cover: false)
        }
        accessibilityLabel = [Self.spoken(alert, now: now), titleLabel.isHidden ? nil : alert.title, Self.place(alert), live == nil ? nil : String(localized: "Live now", comment: "Live alerts, VoiceOver")]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: ", ")
        accessibilityValue = unread ? String(localized: "New", comment: "Live alerts, VoiceOver for an unread alert") : nil
    }

    /// The line under the title: the category, the video's length and views, who clipped it, the emote services.
    private static func place(_ alert: LiveAlert) -> String {
        switch alert.kind {
        case .live:
            return alert.gameName
        case .category:
            return alert.previousGameName.isEmpty ? "" : String(localized: "from \(alert.previousGameName)", comment: "Live alerts, the category a favorite left")
        case .record:
            return String(localized: "up from \(alert.extra.count.formatted(.number.notation(.compactName)))", comment: "Activity, a record audience: the channel's best before, as in “up from 900”")
        case .video:
            return String(localized: "\(alert.viewerCount.formatted(.number.notation(.compactName))) views", comment: "Activity, a video's views")
        case .clip:
            return String(localized: "clipped by \(alert.gameName)", comment: "Activity, who made a clip")
        case .emotes:
            return alert.gameName.split(separator: ",").compactMap { EmoteProvider(rawValue: String($0))?.displayName }.joined(separator: ", ")
        case .release:
            return String(localized: "Played by \(alert.extra.count) of your channels", comment: "Activity, a game coming out that the viewer's channels played this month")
        }
    }

    private func configurePicture(_ alert: LiveAlert, live: LiveStream?) {
        if let live, alert.kind == .live || alert.kind == .category || alert.kind == .record {
            pictureBox.isHidden = false
            livePill.isHidden = false
            viewers.text = " \(live.viewerCount.formatted(.number.notation(.compactName))) "
            viewers.isHidden = false
            let scale = traitCollection.displayScale
            loadPicture(live.thumbnailURL(width: Int(112 * scale), height: Int(63 * scale)))
            return
        }
        guard alert.kind == .video || alert.kind == .clip, let url = alert.extra.imageURLs.first.flatMap(URL.init(string:)) else {
            pictureBox.isHidden = true
            return
        }
        pictureBox.isHidden = false
        livePill.isHidden = true
        viewers.isHidden = false
        viewers.text = alert.kind == .video
            ? " \(Duration.seconds(alert.extra.count).formatted(.time(pattern: alert.extra.count >= 3_600 ? .hourMinuteSecond : .minuteSecond))) "
            : " ▶︎ \(alert.viewerCount.formatted(.number.notation(.compactName))) "
        loadPicture(url)
    }

    private func showEmotes(_ urls: [String]) {
        emoteStrip.superview?.isHidden = urls.isEmpty
        emoteTasks.forEach { $0.cancel() }
        emoteTasks = []
        let views = emoteStrip.arrangedSubviews.compactMap { $0 as? UIImageView }
        let id = currentID
        for (index, view) in views.enumerated() {
            view.image = nil
            guard index < urls.count, let url = URL(string: urls[index]) else {
                view.isHidden = true
                continue
            }
            view.isHidden = false
            if let cached = images.cachedImage(for: url) {
                view.image = cached
                continue
            }
            let scale = traitCollection.displayScale
            emoteTasks.append(Task { [weak self, weak view] in
                let image = await self?.images.image(for: url, targetScale: scale)
                guard let self, !Task.isCancelled, self.currentID == id else { return }
                view?.image = image
            })
        }
    }

    /// The whole sentence is one translation, with the channel's name set in bold wherever the language puts it.
    private static func headline(_ alert: LiveAlert) -> NSAttributedString {
        let body = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15))
        let bold = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        let count = alert.viewerCount.formatted(.number.notation(.compactName))
        let sentence: String = switch alert.kind {
        case .live: String(localized: "\(alert.displayName) went live", comment: "Live alerts inbox, a channel went live")
        case .category: String(localized: "\(alert.displayName) switched to \(alert.gameName)", comment: "Live alert notification title when a favorite changes category")
        case .record: String(localized: "\(alert.displayName) drew a record \(count) viewers", comment: "Activity, a channel's biggest audience since Embr started watching it")
        case .video: alert.gameName == "highlight"
            ? String(localized: "\(alert.displayName) posted a highlight", comment: "Activity, a channel published a highlight")
            : String(localized: "\(alert.displayName) uploaded a video", comment: "Activity, a channel uploaded a video")
        case .clip: String(localized: "A clip of \(alert.displayName) is taking off", comment: "Activity, a channel's clip is getting far more views than its others")
        case .emotes: alert.extra.count == 1
            ? String(localized: "\(alert.displayName) added a new emote", comment: "Activity, a channel added one emote")
            : String(localized: "\(alert.displayName) added \(alert.extra.count) new emotes", comment: "Activity, a channel added several emotes")
        case .release: String(localized: "\(alert.displayName) is out", comment: "Activity, a game the viewer's channels play came out")
        }
        let text = NSMutableAttributedString(string: sentence, attributes: [.font: body, .foregroundColor: Theme.primaryText])
        let name = (sentence as NSString).range(of: alert.displayName)
        if name.location != NSNotFound { text.addAttribute(.font, value: bold, range: name) }
        return text
    }

    private static let shortAgo = ago(.abbreviated)
    private static let spokenAgo = ago(.full)

    /// Kept for the life of the app: building a formatter for every row costs more than formatting its date.
    private static func ago(_ style: RelativeDateTimeFormatter.UnitsStyle) -> RelativeDateTimeFormatter {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = style
        return formatter
    }

    static func when(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return String(localized: "now", comment: "Live alerts, a moment ago") }
        return shortAgo.localizedString(for: date, relativeTo: now)
    }

    private static func spoken(_ alert: LiveAlert, now: Date) -> String {
        let when = spokenAgo.localizedString(for: alert.at, relativeTo: now)
        return switch alert.kind {
        case .live: String(localized: "\(alert.displayName) went live \(when)", comment: "Live alerts, VoiceOver")
        case .category: String(localized: "\(alert.displayName) switched to \(alert.gameName) \(when)", comment: "Live alerts, VoiceOver")
        default: "\(headline(alert).string), \(when)"
        }
    }

    private func loadAvatar(_ url: URL?, id: String, cover: Bool) {
        avatarTask?.cancel()
        guard let url else { return }
        let scale = traitCollection.displayScale
        if !cover, let cached = images.cachedAvatar(for: url, side: 40, scale: scale) {
            avatar.image = cached
            return
        }
        if cover, let cached = images.cachedImage(for: url) {
            avatar.image = cached
            return
        }
        avatarTask = Task { [weak self] in
            let image = cover ? await self?.images.image(for: url, targetScale: scale) : await self?.images.avatarImage(for: url, side: 40, scale: scale)
            guard let self, let image, !Task.isCancelled, self.currentID == id else { return }
            self.avatar.reveal(image)
        }
    }

    private func loadPicture(_ url: URL?) {
        pictureTask?.cancel()
        picture.image = nil
        guard let url else { return }
        if let cached = images.cachedImage(for: url) {
            picture.image = cached
            return
        }
        let id = currentID
        let scale = traitCollection.displayScale
        pictureTask = Task { [weak self] in
            let image = await self?.images.image(for: url, targetScale: scale)
            guard let self, !Task.isCancelled, self.currentID == id else { return }
            self.picture.reveal(image)
        }
    }

    private func setUp() {
        dot.layer.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false

        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.backgroundColor = Theme.surface
        avatar.layer.cornerRadius = 20
        avatar.translatesAutoresizingMaskIntoConstraints = false

        headline.numberOfLines = 3
        headline.adjustsFontForContentSizeCategory = true
        titleLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 14))
        titleLabel.textColor = Theme.secondaryText
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontForContentSizeCategory = true
        detail.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .medium))
        detail.textColor = Theme.secondaryText
        detail.numberOfLines = 2
        detail.adjustsFontForContentSizeCategory = true

        emoteStrip.axis = .horizontal
        emoteStrip.spacing = 6
        emoteStrip.alignment = .center
        for _ in 0..<8 {
            let emote = UIImageView()
            emote.contentMode = .scaleAspectFit
            emote.widthAnchor.constraint(equalToConstant: 28).isActive = true
            emote.heightAnchor.constraint(equalToConstant: 28).isActive = true
            emoteStrip.addArrangedSubview(emote)
        }
        let emoteRow = UIStackView(arrangedSubviews: [emoteStrip, UIView()])
        emoteRow.axis = .horizontal

        let labels = UIStackView(arrangedSubviews: [headline, titleLabel, emoteRow, detail])
        labels.axis = .vertical
        labels.spacing = 2
        labels.setCustomSpacing(6, after: headline)
        labels.setCustomSpacing(6, after: emoteRow)

        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerRadius = 8
        picture.backgroundColor = Theme.surface
        picture.translatesAutoresizingMaskIntoConstraints = false
        livePill.text = String(localized: "LIVE", comment: "Live alerts, on a stream's picture")
        livePill.font = .systemFont(ofSize: 10, weight: .heavy)
        livePill.textColor = .white
        livePill.backgroundColor = Theme.liveDot
        livePill.textAlignment = .center
        livePill.layer.cornerRadius = 4
        livePill.clipsToBounds = true
        livePill.translatesAutoresizingMaskIntoConstraints = false
        viewers.font = .monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        viewers.textColor = .white
        viewers.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        viewers.textAlignment = .center
        viewers.layer.cornerRadius = 4
        viewers.clipsToBounds = true
        viewers.translatesAutoresizingMaskIntoConstraints = false
        pictureBox.translatesAutoresizingMaskIntoConstraints = false
        pictureBox.addSubview(picture)
        pictureBox.addSubview(livePill)
        pictureBox.addSubview(viewers)

        let row = UIStackView(arrangedSubviews: [avatar, labels, pictureBox])
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(dot)
        contentView.addSubview(row)

        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            dot.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            dot.trailingAnchor.constraint(equalTo: avatar.leadingAnchor, constant: -6),
            avatar.widthAnchor.constraint(equalToConstant: 40),
            avatar.heightAnchor.constraint(equalToConstant: 40),
            pictureBox.widthAnchor.constraint(equalToConstant: 112),
            pictureBox.heightAnchor.constraint(equalToConstant: 63),
            picture.topAnchor.constraint(equalTo: pictureBox.topAnchor),
            picture.bottomAnchor.constraint(equalTo: pictureBox.bottomAnchor),
            picture.leadingAnchor.constraint(equalTo: pictureBox.leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: pictureBox.trailingAnchor),
            livePill.topAnchor.constraint(equalTo: pictureBox.topAnchor, constant: 4),
            livePill.leadingAnchor.constraint(equalTo: pictureBox.leadingAnchor, constant: 4),
            livePill.widthAnchor.constraint(equalToConstant: 32),
            livePill.heightAnchor.constraint(equalToConstant: 15),
            viewers.bottomAnchor.constraint(equalTo: pictureBox.bottomAnchor, constant: -4),
            viewers.leadingAnchor.constraint(equalTo: pictureBox.leadingAnchor, constant: 4),
            viewers.heightAnchor.constraint(equalToConstant: 15),
            viewers.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
}
