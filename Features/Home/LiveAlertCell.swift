import UIKit
import EmbrCore

/// One alert in the inbox: who, what happened and when, the stream's title and category, and while the stream is
/// still on, its picture with the audience on it.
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
    private let images: ImageLoading = AppContainer.shared.images
    private var avatarTask: Task<Void, Never>?
    private var pictureTask: Task<Void, Never>?
    private var currentID: String?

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
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        var background = UIBackgroundConfiguration.listCell().updated(for: state)
        background.backgroundColor = state.isHighlighted || state.isSelected ? Theme.surfaceElevated : .clear
        backgroundConfiguration = background
    }

    func configure(_ alert: LiveAlert, unread: Bool, live: LiveStream?, avatarURL: URL?, now: Date) {
        currentID = alert.id
        dot.alpha = unread ? 1 : 0
        dot.backgroundColor = Theme.accent
        headline.attributedText = Self.headline(alert)
        titleLabel.text = alert.title
        titleLabel.isHidden = alert.title.isEmpty
        let place: String = switch alert.kind {
        case .live: alert.gameName
        case .category: alert.previousGameName.isEmpty ? "" : String(localized: "from \(alert.previousGameName)", comment: "Live alerts, the category a favorite left")
        }
        detail.text = [place, Self.when(alert.at, now: now)].filter { !$0.isEmpty }.joined(separator: " · ")
        pictureBox.isHidden = live == nil
        if let live {
            viewers.text = " \(live.viewerCount.formatted(.number.notation(.compactName))) "
            loadPicture(live)
        }
        avatar.image = ChatterAvatars.shared.letter(alert.displayName, color: Theme.accent, traits: traitCollection)
        loadAvatar(avatarURL, id: alert.id)
        accessibilityLabel = [Self.spoken(alert, now: now), alert.title, alert.gameName, live == nil ? nil : String(localized: "Live now", comment: "Live alerts, VoiceOver")]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: ", ")
        accessibilityValue = unread ? String(localized: "New", comment: "Live alerts, VoiceOver for an unread alert") : nil
    }

    /// The whole sentence is one translation, with the channel's name set in bold wherever the language puts it.
    private static func headline(_ alert: LiveAlert) -> NSAttributedString {
        let body = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15))
        let bold = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        let sentence: String = switch alert.kind {
        case .live: String(localized: "\(alert.displayName) went live", comment: "Live alerts inbox, a channel went live")
        case .category: String(localized: "\(alert.displayName) switched to \(alert.gameName)", comment: "Live alert notification title when a favorite changes category")
        }
        let text = NSMutableAttributedString(string: sentence, attributes: [.font: body, .foregroundColor: Theme.primaryText])
        let name = (sentence as NSString).range(of: alert.displayName)
        if name.location != NSNotFound { text.addAttribute(.font, value: bold, range: name) }
        return text
    }

    static func when(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return String(localized: "now", comment: "Live alerts, a moment ago") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }

    private static func spoken(_ alert: LiveAlert, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        let when = formatter.localizedString(for: alert.at, relativeTo: now)
        return switch alert.kind {
        case .live: String(localized: "\(alert.displayName) went live \(when)", comment: "Live alerts, VoiceOver")
        case .category: String(localized: "\(alert.displayName) switched to \(alert.gameName) \(when)", comment: "Live alerts, VoiceOver")
        }
    }

    private func loadAvatar(_ url: URL?, id: String) {
        avatarTask?.cancel()
        guard let url else { return }
        let scale = traitCollection.displayScale
        if let cached = images.cachedAvatar(for: url, side: 40, scale: scale) {
            avatar.image = cached
            return
        }
        avatarTask = Task { [weak self] in
            let image = await self?.images.avatarImage(for: url, side: 40, scale: scale)
            guard let self, let image, !Task.isCancelled, self.currentID == id else { return }
            self.avatar.image = image
        }
    }

    private func loadPicture(_ live: LiveStream) {
        pictureTask?.cancel()
        let scale = traitCollection.displayScale
        guard let url = live.thumbnailURL(width: Int(112 * scale), height: Int(63 * scale)) else { return }
        if let cached = images.cachedImage(for: url) {
            picture.image = cached
            return
        }
        let id = currentID
        pictureTask = Task { [weak self] in
            let image = await self?.images.image(for: url, targetScale: scale)
            guard let self, !Task.isCancelled, self.currentID == id else { return }
            self.picture.image = image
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

        headline.numberOfLines = 2
        headline.adjustsFontForContentSizeCategory = true
        titleLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 14))
        titleLabel.textColor = Theme.secondaryText
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontForContentSizeCategory = true
        detail.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .medium))
        detail.textColor = Theme.secondaryText
        detail.adjustsFontForContentSizeCategory = true

        let labels = UIStackView(arrangedSubviews: [headline, titleLabel, detail])
        labels.axis = .vertical
        labels.spacing = 2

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
