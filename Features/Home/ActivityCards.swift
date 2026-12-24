import UIKit
import EmbrCore

/// A card in Activity's Coming Up row: a favorite's next scheduled stream with a bell that asks for a notification when
/// it starts (or the word that it was called off), or a game the viewer's channels play coming out, with its cover.
@MainActor
final class ComingUpCell: UICollectionViewCell {
    var onRemind: (() -> Void)?

    private let art = UIImageView()
    private let eyebrow = UILabel()
    private let name = UILabel()
    private let title = UILabel()
    private let footer = UILabel()
    private let bell = UIButton(type: .system)
    private let images: ImageLoading = AppContainer.shared.images
    private var artTask: Task<Void, Never>?
    private var currentID: String?
    private var artWidth: NSLayoutConstraint!
    private var artHeight: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        artTask?.cancel()
        art.image = nil
        currentID = nil
        onRemind = nil
    }

    override var isHighlighted: Bool {
        didSet { contentView.backgroundColor = isHighlighted ? Theme.surfaceElevated : Theme.surface }
    }

    func configure(_ item: ComingUp, avatarURL: URL?, reminded: Bool, now: Date) {
        currentID = item.id
        switch item {
        case .stream(let upcoming):
            art.layer.cornerRadius = 22
            artWidth.constant = 44
            artHeight.constant = 44
            art.image = ChatterAvatars.shared.letter(upcoming.channel.name, color: Theme.accent, traits: traitCollection)
            load(avatarURL, avatar: true)
            name.text = upcoming.channel.name
            eyebrow.text = upcoming.isCanceled
                ? String(localized: "Canceled", comment: "Activity, a scheduled stream the channel called off")
                : Self.when(upcoming.start, now: now)
            eyebrow.textColor = upcoming.isCanceled ? NoticePalette.problem.color : Theme.accent
            let words = upcoming.title.isEmpty ? upcoming.category : upcoming.title
            title.attributedText = NSAttributedString(string: words, attributes: upcoming.isCanceled ? [.strikethroughStyle: NSUnderlineStyle.single.rawValue] : [:])
            footer.text = upcoming.title.isEmpty ? nil : upcoming.category
            bell.isHidden = upcoming.isCanceled
            bell.setImage(UIImage(systemName: reminded ? "bell.fill" : "bell"), for: .normal)
            bell.tintColor = reminded ? Theme.accent : Theme.secondaryText
            bell.accessibilityLabel = reminded
                ? String(localized: "Reminder on", comment: "Activity, VoiceOver for the bell on a scheduled stream that will notify")
                : String(localized: "Remind Me", comment: "Activity, the bell on a scheduled stream")
            accessibilityLabel = [upcoming.channel.name, eyebrow.text, words, footer.text].compactMap { $0 }.joined(separator: ", ")
        case .release(let release):
            art.layer.cornerRadius = 6
            artWidth.constant = 48
            artHeight.constant = 64
            art.image = nil
            load(URL(string: release.coverURL), avatar: false)
            name.text = release.name
            eyebrow.text = Self.releaseDay(release.date, now: now)
            eyebrow.textColor = NoticePalette.good.color
            title.attributedText = NSAttributedString(string: release.parentName.isEmpty
                ? String(localized: "New game", comment: "Activity, a game coming out that is not an expansion")
                : String(localized: "Expansion for \(release.parentName)", comment: "Activity, a game coming out that expands another"))
            footer.text = String(localized: "Played by \(release.channels) of your channels", comment: "Activity, a game coming out that the viewer's channels played this month")
            bell.isHidden = true
            accessibilityLabel = [release.name, eyebrow.text, title.attributedText?.string, footer.text].compactMap { $0 }.joined(separator: ", ")
        }
        if !bell.isHidden {
            accessibilityCustomActions = [UIAccessibilityCustomAction(name: bell.accessibilityLabel ?? "") { [weak self] _ in
                self?.onRemind?()
                return true
            }]
        } else {
            accessibilityCustomActions = nil
        }
    }

    /// "in 2 hr · 21:00", "Tomorrow 19:00".
    static func when(_ start: Date, now: Date) -> String {
        let time = start.formatted(date: .omitted, time: .shortened)
        if start <= now { return String(localized: "Starting now", comment: "Activity, a scheduled stream whose time has come") }
        if start.timeIntervalSince(now) < 6 * 3_600 {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            return [formatter.localizedString(for: start, relativeTo: now), time].dotted
        }
        let calendar = Calendar.current
        if calendar.isDateInToday(start) { return String(localized: "Today \(time)", comment: "Activity, a scheduled stream later today") }
        if calendar.isDateInTomorrow(start) { return String(localized: "Tomorrow \(time)", comment: "Activity, a scheduled stream tomorrow") }
        return start.formatted(.dateTime.weekday(.abbreviated).hour().minute().atLineStart)
    }

    static func releaseDay(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Out today", comment: "Activity, a game released today") }
        if calendar.isDateInTomorrow(date) { return String(localized: "Out tomorrow", comment: "Activity, a game released tomorrow") }
        return String(localized: "Out \(date.formatted(.dateTime.weekday(.wide)))", comment: "Activity, the weekday a game comes out, as in “Out Friday”")
    }

    private func load(_ url: URL?, avatar: Bool) {
        artTask?.cancel()
        guard let url else { return }
        let id = currentID
        let scale = traitCollection.displayScale
        if avatar, let cached = images.cachedAvatar(for: url, side: 44, scale: scale) {
            art.image = cached
            return
        }
        if !avatar, let cached = images.cachedImage(for: url) {
            art.image = cached
            return
        }
        artTask = Task { [weak self] in
            let image = avatar ? await self?.images.avatarImage(for: url, side: 44, scale: scale) : await self?.images.image(for: url, targetScale: scale)
            guard let self, let image, !Task.isCancelled, self.currentID == id else { return }
            self.art.image = image
        }
    }

    private func setUp() {
        contentView.backgroundColor = Theme.surface
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        art.contentMode = .scaleAspectFill
        art.clipsToBounds = true
        art.backgroundColor = Theme.surfaceElevated
        art.translatesAutoresizingMaskIntoConstraints = false
        artWidth = art.widthAnchor.constraint(equalToConstant: 44)
        artHeight = art.heightAnchor.constraint(equalToConstant: 44)

        eyebrow.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .bold))
        eyebrow.adjustsFontForContentSizeCategory = true
        eyebrow.adjustsFontSizeToFitWidth = true
        eyebrow.minimumScaleFactor = 0.75
        name.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        name.textColor = Theme.primaryText
        name.adjustsFontForContentSizeCategory = true
        title.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        title.textColor = Theme.secondaryText
        title.numberOfLines = 2
        title.adjustsFontForContentSizeCategory = true
        footer.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .medium))
        footer.textColor = Theme.secondaryText
        footer.adjustsFontForContentSizeCategory = true

        bell.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold), forImageIn: .normal)
        bell.addAction(UIAction { [weak self] _ in self?.onRemind?() }, for: .primaryActionTriggered)
        bell.translatesAutoresizingMaskIntoConstraints = false

        let heading = UIStackView(arrangedSubviews: [eyebrow, name])
        heading.axis = .vertical
        heading.spacing = 1
        let top = UIStackView(arrangedSubviews: [art, heading, bell])
        top.axis = .horizontal
        top.alignment = .center
        top.spacing = 10
        let column = UIStackView(arrangedSubviews: [top, title, footer])
        column.axis = .vertical
        column.spacing = 6
        column.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(column)
        NSLayoutConstraint.activate([
            artWidth,
            artHeight,
            bell.widthAnchor.constraint(equalToConstant: 36),
            bell.heightAnchor.constraint(equalToConstant: 36),
            column.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            column.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            column.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            column.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
}

/// A conversation in Activity's whisper row: who, how many are new and the last thing said.
@MainActor
final class WhisperCardCell: UICollectionViewCell {
    private let avatar = UIImageView()
    private let name = UILabel()
    private let badge = UILabel()
    private let last = UILabel()
    private let images: ImageLoading = AppContainer.shared.images
    private var avatarTask: Task<Void, Never>?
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
        avatar.image = nil
        currentID = nil
    }

    override var isHighlighted: Bool {
        didSet { contentView.backgroundColor = isHighlighted ? Theme.surfaceElevated : Theme.surface }
    }

    func configure(_ thread: WhisperThread, avatarURL: URL?, now: Date) {
        currentID = thread.id
        name.text = thread.partner.name
        badge.text = thread.unread > 0 ? " \(thread.unread) " : nil
        badge.isHidden = thread.unread == 0
        let latest = thread.latest
        let said = latest.map { $0.isOutgoing ? String(localized: "You: \($0.text)", comment: "Activity, the last whisper in a conversation when the viewer sent it") : $0.text } ?? ""
        last.text = said
        last.textColor = thread.unread > 0 ? Theme.primaryText : Theme.secondaryText
        avatar.image = ChatterAvatars.shared.letter(thread.partner.name, color: Theme.accent, traits: traitCollection)
        accessibilityLabel = [thread.partner.name, said, latest.map { LiveAlertCell.when($0.at, now: now) }].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = thread.unread > 0 ? String(localized: "\(thread.unread) new", comment: "Activity, VoiceOver for unread whispers") : nil
        guard let url = avatarURL else { return }
        let scale = traitCollection.displayScale
        if let cached = images.cachedAvatar(for: url, side: 36, scale: scale) {
            avatar.image = cached
            return
        }
        let id = thread.id
        avatarTask = Task { [weak self] in
            let image = await self?.images.avatarImage(for: url, side: 36, scale: scale)
            guard let self, let image, !Task.isCancelled, self.currentID == id else { return }
            self.avatar.image = image
        }
    }

    private func setUp() {
        contentView.backgroundColor = Theme.surface
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.layer.cornerRadius = 18
        avatar.translatesAutoresizingMaskIntoConstraints = false
        name.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        name.textColor = Theme.primaryText
        name.adjustsFontForContentSizeCategory = true
        badge.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        badge.textColor = NoticePalette.onCount
        badge.backgroundColor = NoticePalette.count
        badge.layer.cornerRadius = 9
        badge.clipsToBounds = true
        badge.textAlignment = .center
        badge.keepOwnWidth()
        last.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        last.numberOfLines = 2
        last.adjustsFontForContentSizeCategory = true

        let top = UIStackView(arrangedSubviews: [avatar, name, badge])
        top.axis = .horizontal
        top.alignment = .center
        top.spacing = 8
        let column = UIStackView(arrangedSubviews: [top, last])
        column.axis = .vertical
        column.spacing = 6
        column.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(column)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 36),
            avatar.heightAnchor.constraint(equalToConstant: 36),
            badge.heightAnchor.constraint(equalToConstant: 18),
            badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            column.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            column.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            column.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            column.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
}
