import UIKit
import Combine
import EmbrCore

/// One person's story on the channel, from everything the activity page kept: when they followed, how long they have
/// subscribed, what they cheered, gifted and raided with, and each moment with what they wrote, with a thank-you for
/// what is still unthanked and a shout-out while live.
final class ActivityPersonViewController: UIViewController {
    var onThank: (([ActivityEntry]) -> Void)?

    private let userID: String
    private let store: ActivityStore
    private let session: StudioSession
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private var cancellables = Set<AnyCancellable>()

    init(userID: String, store: ActivityStore, session: StudioSession) {
        self.userID = userID
        self.store = store
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = ActivityLook.current().background
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            stack.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
        ])
        store.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        render()
    }

    private func render() {
        guard let person = store.person(userID) else { return }
        let look = ActivityLook.current()
        let member = ActivityMembers.look(for: userID, isSample: store.isSample)
        navigationItem.title = person.userName
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.addArrangedSubview(header(person, member: member))
        stack.addArrangedSubview(stats(person, look: look))
        if let actions = actions(person, look: look) { stack.addArrangedSubview(actions) }
        let heading = UILabel()
        heading.text = String(localized: "MOMENTS", comment: "Studio activity, a person's moments heading")
        heading.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 12, weight: .heavy), maximumPointSize: 18)
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = StudioPalette.muted
        stack.addArrangedSubview(heading)
        stack.setCustomSpacing(6, after: heading)
        for entry in person.entries {
            stack.addArrangedSubview(row(entry, look: look))
        }
    }

    private func header(_ person: ActivityPerson, member: SupporterDirectory.Look?) -> UIView {
        let avatar = ActivityAvatarView(size: 64)
        avatar.show(name: person.userName, symbol: nil, tint: ActivityAvatarView.steadyTint(for: person.userName), member: member?.color.color)
        let name = UILabel()
        name.text = person.userName
        name.font = UIFontMetrics(forTextStyle: .title1).scaledFont(for: .systemFont(ofSize: 26, weight: .heavy), maximumPointSize: 38)
        name.adjustsFontForContentSizeCategory = true
        name.textColor = member?.color.color ?? StudioPalette.text
        name.numberOfLines = 0
        if let member, member.nameStyle == .glow {
            name.layer.shadowColor = member.color.color.cgColor
            name.layer.shadowRadius = 8
            name.layer.shadowOpacity = 0.9
            name.layer.shadowOffset = .zero
        }
        let lines = UIStackView(arrangedSubviews: [name])
        lines.axis = .vertical
        lines.spacing = 3
        if let member {
            let tag = UILabel()
            let text = NSMutableAttributedString()
            let flame = NSTextAttachment(image: UIImage(systemName: "flame.fill")?.withTintColor(member.color.color, renderingMode: .alwaysOriginal) ?? UIImage())
            text.append(NSAttributedString(attachment: flame))
            let words = member.number.map { String(localized: " Founding Member #\($0) of Embr", comment: "Studio activity, a person who is an Embr Founding Member") }
                ?? String(localized: " Founding Member of Embr", comment: "Studio activity, a person who is an Embr Founding Member")
            text.append(NSAttributedString(string: words))
            tag.attributedText = text
            tag.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .bold), maximumPointSize: 22)
            tag.adjustsFontForContentSizeCategory = true
            tag.textColor = member.color.color
            tag.numberOfLines = 0
            lines.addArrangedSubview(tag)
        }
        let since = UILabel()
        since.text = Self.since(person)
        since.font = .preferredFont(forTextStyle: .subheadline)
        since.adjustsFontForContentSizeCategory = true
        since.textColor = StudioPalette.muted
        since.numberOfLines = 0
        lines.addArrangedSubview(since)
        let row = UIStackView(arrangedSubviews: [avatar, lines])
        row.spacing = 14
        row.alignment = .center
        return row
    }

    /// When they first showed up, in the page's own words: a follow date when it was kept, otherwise the first moment.
    static func since(_ person: ActivityPerson) -> String {
        if let followed = person.followedAt {
            let days = Calendar.current.dateComponents([.day], from: followed, to: Date()).day ?? 0
            if days == 0 { return String(localized: "Followed today", comment: "Studio activity, a person who followed today") }
            if days == 1 { return String(localized: "Followed yesterday", comment: "Studio activity, a person who followed yesterday") }
            return String(localized: "Following since \(followed.formatted(date: .abbreviated, time: .omitted)), \(days) days", comment: "Studio activity, how long a person has followed")
        }
        return String(localized: "First seen \(person.firstSeen.formatted(date: .abbreviated, time: .omitted))", comment: "Studio activity, when a person first showed up")
    }

    private func stats(_ person: ActivityPerson, look: ActivityLook) -> UIView {
        let tiles: [(String, String, ActivityEntry.Kind)] = [
            (person.subscribedMonths.formatted(), String(localized: "Months Subbed", comment: "Studio activity, a person's stat"), .subscription),
            (person.bits.formatted(), String(localized: "Bits", comment: "Studio activity, a person's stat"), .cheer),
            (person.gifted.formatted(), String(localized: "Gifted", comment: "Studio activity, a person's stat"), .giftBomb),
            (person.raids > 0 ? person.biggestRaid.formatted() : "0", String(localized: "Raid Size", comment: "Studio activity, a person's stat: their biggest raid"), .raid),
            (person.streams.formatted(), String(localized: "Streams", comment: "Studio activity, a person's stat: streams they did something in"), .follow),
        ]
        let grid = UIStackView()
        grid.axis = .horizontal
        grid.distribution = .fillEqually
        grid.spacing = 6
        for (value, label, kind) in tiles {
            let number = UILabel()
            number.text = value
            number.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 20, weight: .heavy), maximumPointSize: 30)
            number.adjustsFontForContentSizeCategory = true
            number.adjustsFontSizeToFitWidth = true
            number.minimumScaleFactor = 0.6
            number.textAlignment = .center
            number.textColor = value == "0" ? StudioPalette.muted.withAlphaComponent(0.6) : ActivityFormat.tint(kind)
            let caption = UILabel()
            caption.text = label
            caption.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .semibold), maximumPointSize: 16)
            caption.adjustsFontForContentSizeCategory = true
            caption.adjustsFontSizeToFitWidth = true
            caption.minimumScaleFactor = 0.7
            caption.textAlignment = .center
            caption.textColor = StudioPalette.muted
            let tile = UIStackView(arrangedSubviews: [number, caption])
            tile.axis = .vertical
            tile.spacing = 2
            tile.isAccessibilityElement = true
            tile.accessibilityLabel = "\(value) \(label)"
            grid.addArrangedSubview(tile)
        }
        return card(grid, look: look)
    }

    private func actions(_ person: ActivityPerson, look: ActivityLook) -> UIView? {
        var buttons: [UIButton] = []
        let unthanked = person.entries.filter(\.needsThanks)
        if !unthanked.isEmpty {
            buttons.append(button(String(localized: "Thank in Chat", comment: "Studio activity action"), symbol: "text.bubble.fill", prominent: true, look: look) { [weak self] in
                self?.onThank?(unthanked)
            })
        }
        let snapshot = session.snapshot
        if snapshot.can(.moderation), snapshot.isLive, !snapshot.isSample {
            buttons.append(button(String(localized: "Shout Out", comment: "Studio activity action"), symbol: "megaphone.fill", prominent: false, look: look) { [weak self] in
                self?.shoutout()
            })
        }
        guard !buttons.isEmpty else { return nil }
        let row = UIStackView(arrangedSubviews: buttons)
        row.spacing = 10
        row.distribution = .fillEqually
        return row
    }

    private func button(_ title: String, symbol: String, prominent: Bool, look: ActivityLook, action: @escaping () -> Void) -> UIButton {
        var configuration: UIButton.Configuration = prominent ? .filled() : .tinted()
        configuration.cornerStyle = .capsule
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePadding = 6
        configuration.baseBackgroundColor = look.accent
        configuration.baseForegroundColor = prominent ? UIColor(white: 0.05, alpha: 1) : look.accent
        var text = AttributedString(title)
        text.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .bold), maximumPointSize: 22)
        configuration.attributedTitle = text
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 12, bottom: 11, trailing: 12)
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func row(_ entry: ActivityEntry, look: ActivityLook) -> UIView {
        let icon = UIImageView(image: UIImage(systemName: ActivityFormat.symbol(entry.kind)))
        icon.tintColor = ActivityFormat.tint(entry.kind)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)
        icon.contentMode = .center
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        let phrase = UILabel()
        phrase.text = ActivityFormat.phrase(entry)
        phrase.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 24)
        phrase.adjustsFontForContentSizeCategory = true
        phrase.textColor = StudioPalette.text
        phrase.numberOfLines = 0
        let when = UILabel()
        when.text = entry.at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        when.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .medium), maximumPointSize: 18)
        when.adjustsFontForContentSizeCategory = true
        when.textColor = StudioPalette.muted
        let text = UIStackView(arrangedSubviews: [phrase, when])
        text.axis = .vertical
        text.spacing = 2
        let words = ActivityFormat.spoken(entry.message)
        if !words.isEmpty {
            let quote = UILabel()
            quote.text = "“\(words)”"
            quote.font = look.messageFont(14)
            quote.textColor = StudioPalette.muted
            quote.numberOfLines = 0
            text.addArrangedSubview(quote)
        }
        let mark = UIImageView(image: UIImage(systemName: entry.thanked ? "checkmark.circle.fill" : "circle"))
        mark.tintColor = entry.thanked ? StudioPalette.good : look.accent
        mark.isHidden = !entry.isSupport
        mark.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, text, mark])
        row.spacing = 10
        row.alignment = .top
        let card = card(row, look: look)
        card.isAccessibilityElement = true
        card.accessibilityLabel = [ActivityFormat.phrase(entry), when.text, words.isEmpty ? nil : words, entry.isSupport ? (entry.thanked ? String(localized: "Thanked", comment: "Studio activity, accessibility") : String(localized: "Not thanked yet", comment: "Studio activity, accessibility")) : nil].compactMap { $0 }.joined(separator: ", ")
        return card
    }

    private func card(_ content: UIView, look: ActivityLook) -> UIView {
        let card = UIView()
        card.backgroundColor = look.surface
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = StudioPalette.line.cgColor
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
        ])
        return card
    }

    private func shoutout() {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.session.shoutout(toBroadcasterID: self.userID)
                Haptics.notify(.success)
                StudioToast.show(String(localized: "Shout-out sent", comment: "Studio activity toast"), in: self.view)
            } catch {
                StudioToast.show(String(localized: "Twitch couldn't send the shout-out right now.", comment: "Studio activity toast"), in: self.view)
            }
        }
    }
}
