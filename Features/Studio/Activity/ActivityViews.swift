import UIKit
import EmbrCore

/// A round letter for a person, in their Founding Member color or a steady color of their own.
final class ActivityAvatarView: UIView {
    private let letter = UILabel()
    private let icon = UIImageView()
    private let ring = CAShapeLayer()

    init(size: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        icon.tintColor = UIColor(white: 0.05, alpha: 1)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: size * 0.4, weight: .bold)
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        letter.font = .systemFont(ofSize: size * 0.42, weight: .bold)
        letter.textAlignment = .center
        letter.textColor = UIColor(white: 0.05, alpha: 1)
        letter.translatesAutoresizingMaskIntoConstraints = false
        addSubview(letter)
        layer.cornerRadius = size / 2
        ring.fillColor = UIColor.clear.cgColor
        ring.lineWidth = 2
        layer.addSublayer(ring)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            letter.centerXAnchor.constraint(equalTo: centerXAnchor),
            letter.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        ring.path = UIBezierPath(ovalIn: bounds.insetBy(dx: -3, dy: -3)).cgPath
    }

    func show(name: String, symbol: String?, tint: UIColor, member: UIColor?) {
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        icon.isHidden = symbol == nil
        letter.isHidden = symbol != nil
        letter.text = name.first.map { String($0).uppercased() } ?? "?"
        backgroundColor = member ?? tint
        ring.strokeColor = member?.withAlphaComponent(0.9).cgColor ?? UIColor.clear.cgColor
    }

    /// A color that stays the same for a name, from the same family as Studio's alert colors.
    static func steadyTint(for name: String) -> UIColor {
        let tints: [UIColor] = [
            UIColor(red: 0.61, green: 0.83, blue: 1, alpha: 1), UIColor(red: 0.79, green: 0.66, blue: 1, alpha: 1),
            UIColor(red: 1, green: 0.83, blue: 0.42, alpha: 1), UIColor(red: 1, green: 0.6, blue: 0.66, alpha: 1),
            UIColor(red: 0.56, green: 0.94, blue: 0.78, alpha: 1), UIColor(red: 1, green: 0.66, blue: 0.45, alpha: 1),
        ]
        let sum = name.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return tints[sum % tints.count]
    }
}

/// The capsules under the title that pick which moments show.
final class ActivityFilterBar: UIView {
    var onSelect: ((ActivityFilter) -> Void)?
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private var buttons: [ActivityFilter: UIButton] = [:]
    private(set) var selected: ActivityFilter = .all

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.clipsToBounds = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -12),
        ])
        for filter in ActivityFilter.allCases {
            var configuration = UIButton.Configuration.filled()
            configuration.cornerStyle = .capsule
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
            configuration.titleLineBreakMode = .byTruncatingTail
            let button = UIButton(configuration: configuration)
            button.addAction(UIAction { [weak self] _ in self?.choose(filter) }, for: .touchUpInside)
            buttons[filter] = button
            stack.addArrangedSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(selected: ActivityFilter, toThank: Int, look: ActivityLook) {
        self.selected = selected
        for (filter, button) in buttons {
            let on = filter == selected
            var configuration = button.configuration
            var title = AttributedString(ActivityFormat.filterTitle(filter, toThank: toThank))
            title.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: on ? .bold : .semibold), maximumPointSize: 20)
            configuration?.attributedTitle = title
            configuration?.baseBackgroundColor = on ? look.accent : look.raised
            configuration?.baseForegroundColor = on ? UIColor(white: 0.05, alpha: 1) : (filter == .toThank && toThank > 0 ? look.accent : StudioPalette.text)
            button.configuration = configuration
            button.accessibilityTraits = on ? [.button, .selected] : .button
        }
    }

    func choose(_ filter: ActivityFilter) {
        guard filter != selected else { return }
        Haptics.selection()
        onSelect?(filter)
    }
}

/// One moment of the page: a person's story with what they wrote, or a wave of follows.
final class ActivityMomentCell: MarginedListCell {
    var onThank: (() -> Void)?
    private let card = UIView()
    private let avatar = ActivityAvatarView(size: 40)
    private let name = UILabel()
    private let flame = UIImageView(image: UIImage(systemName: "flame.fill"))
    private let memberTag = UILabel()
    private let story = UILabel()
    private let quote = UILabel()
    private let time = UILabel()
    private let thank = UIButton(configuration: .filled())
    private let thanked = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private let nameRow = UIStackView()
    private let text = UIStackView()
    private let glow = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .clear
        backgroundConfiguration = background
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        glow.startPoint = CGPoint(x: 0, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 0.5)
        glow.cornerRadius = 16
        card.layer.insertSublayer(glow, at: 0)

        name.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .bold), maximumPointSize: 26)
        name.adjustsFontForContentSizeCategory = true
        name.textColor = StudioPalette.text
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        flame.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .small)
        flame.setContentHuggingPriority(.required, for: .horizontal)
        memberTag.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 11, weight: .heavy), maximumPointSize: 16)
        memberTag.adjustsFontForContentSizeCategory = true
        memberTag.setContentHuggingPriority(.required, for: .horizontal)
        time.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .medium), maximumPointSize: 18)
        time.adjustsFontForContentSizeCategory = true
        time.textColor = StudioPalette.muted
        time.setContentHuggingPriority(.required, for: .horizontal)
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        story.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .medium), maximumPointSize: 22)
        story.adjustsFontForContentSizeCategory = true
        story.textColor = StudioPalette.text.withAlphaComponent(0.86)
        story.numberOfLines = 0
        quote.textColor = StudioPalette.muted
        quote.numberOfLines = 3
        quote.adjustsFontForContentSizeCategory = true

        var thankConfiguration = UIButton.Configuration.filled()
        thankConfiguration.cornerStyle = .capsule
        thankConfiguration.image = UIImage(systemName: "text.bubble.fill")
        thankConfiguration.imagePadding = 5
        thankConfiguration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small)
        thankConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 12)
        var thankTitle = AttributedString(String(localized: "Thank", comment: "Studio activity, the button that thanks someone in chat"))
        thankTitle.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 13, weight: .bold), maximumPointSize: 18)
        thankConfiguration.attributedTitle = thankTitle
        thank.configuration = thankConfiguration
        thank.setContentHuggingPriority(.required, for: .horizontal)
        thank.addAction(UIAction { [weak self] _ in self?.onThank?() }, for: .touchUpInside)
        thanked.tintColor = StudioPalette.good
        thanked.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline)
        thanked.setContentHuggingPriority(.required, for: .horizontal)

        for view in [name, flame, memberTag, UIView(), time] { nameRow.addArrangedSubview(view) }
        nameRow.spacing = 5
        nameRow.alignment = .firstBaseline
        let footer = UIStackView(arrangedSubviews: [UIView(), thanked, thank])
        footer.spacing = 6
        footer.alignment = .center
        for view in [nameRow, story, quote, footer] { text.addArrangedSubview(view) }
        text.axis = .vertical
        text.spacing = 4
        text.setCustomSpacing(8, after: quote)
        let row = UIStackView(arrangedSubviews: [avatar, text])
        row.spacing = 12
        row.alignment = .top
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            card.leadingAnchor.constraint(equalTo: sides.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: sides.trailingAnchor),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            Self.givingWay(row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
        ])
        isAccessibilityElement = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (cell: ActivityMomentCell, _) in cell.placeTime() }
    }

    /// The moment's time ends the name's line, and has a line of its own under it where large letters leave a name too little
    /// room beside it.
    private func placeTime() {
        if traitCollection.stacksRows { text.adopt(time, at: 1) } else { nameRow.adopt(time) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// A row's foot that gives way before its words do. A list lays out the rows it prepares at a height it has guessed, and
    /// in one that was too low the flame beside a name was squeezed. A symbol's baseline moves with its height, so the row
    /// it stands in never came to rest, and the app stood still.
    private static func givingWay(_ foot: NSLayoutConstraint) -> NSLayoutConstraint {
        foot.priority = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue - 1)
        return foot
    }

    /// The glow follows the card, which has its size only once the cell's content is laid out too.
    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layoutIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = card.bounds
        CATransaction.commit()
    }

    func show(_ moment: ActivityMoment, member: SupporterDirectory.Look?, look: ActivityLook, now: Date) {
        let lead = moment.lead
        let kind = lead?.kind ?? .follow
        let big = ActivityFormat.isBig(moment)
        avatar.show(
            name: ActivityFormat.title(moment),
            symbol: moment.shape == .followWave ? "heart.fill" : nil,
            tint: moment.shape == .followWave ? ActivityFormat.tint(.follow) : ActivityFormat.tint(kind),
            member: member?.color.color
        )
        name.text = ActivityFormat.title(moment)
        name.textColor = member?.color.color ?? StudioPalette.text
        if let member, member.nameStyle == .glow {
            name.layer.shadowColor = member.color.color.cgColor
            name.layer.shadowRadius = 6
            name.layer.shadowOpacity = 0.9
            name.layer.shadowOffset = .zero
        } else {
            name.layer.shadowOpacity = 0
        }
        flame.isHidden = member == nil
        flame.tintColor = member?.color.color
        memberTag.isHidden = member?.number == nil
        memberTag.text = member?.number.map { "#\($0)" }
        memberTag.textColor = member?.color.color
        story.text = ActivityFormat.story(moment)
        let message = ActivityFormat.message(moment)
        quote.text = message?.quoted
        quote.font = look.messageFont(14)
        quote.isHidden = message == nil
        time.text = Self.time(moment.at, now: now)
        placeTime()
        let needs = moment.needsThanks
        thank.isHidden = !needs
        thank.configuration?.baseBackgroundColor = look.accent
        thank.configuration?.baseForegroundColor = UIColor(white: 0.05, alpha: 1)
        thanked.isHidden = needs || !moment.isSupport
        thank.superview?.isHidden = thank.isHidden && thanked.isHidden
        card.backgroundColor = look.surface
        card.layer.borderColor = (big ? look.accent.withAlphaComponent(0.75) : StudioPalette.line).cgColor
        glow.isHidden = !big
        glow.colors = [look.accent.withAlphaComponent(0.22).cgColor, look.accent.withAlphaComponent(0.02).cgColor]
        accessibilityLabel = [
            ActivityFormat.title(moment),
            member.map { _ in String(localized: "Founding Member", comment: "Studio activity, accessibility") },
            ActivityFormat.story(moment),
            message,
            time.text,
            needs ? String(localized: "Not thanked yet", comment: "Studio activity, accessibility") : nil,
        ].compactMap { $0 }.joined(separator: ", ")
        accessibilityCustomActions = needs ? [UIAccessibilityCustomAction(name: String(localized: "Thank in Chat", comment: "Studio activity action")) { [weak self] _ in
            self?.onThank?()
            return true
        }] : []
    }

    /// The time of day for today, the day and time before.
    static func time(_ date: Date, now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

/// The page's opening card: the live stream so far, or the last one, in big numbers.
final class ActivityOverviewCell: MarginedListCell {
    var onToThank: (() -> Void)?
    private let card = UIView()
    private let heading = UILabel()
    private let live = UIView()
    private let grid = ActivityTotalsRow()
    private let toThank = UIButton(configuration: .tinted())

    override init(frame: CGRect) {
        super.init(frame: frame)
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .clear
        backgroundConfiguration = background
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = StudioPalette.line.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        heading.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 12, weight: .heavy), maximumPointSize: 18)
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = StudioPalette.muted
        heading.numberOfLines = 0
        live.backgroundColor = StudioPalette.live
        live.layer.cornerRadius = 4
        live.translatesAutoresizingMaskIntoConstraints = false
        toThank.configuration?.cornerStyle = .capsule
        toThank.configuration?.image = UIImage(systemName: "text.bubble.fill")
        toThank.configuration?.imagePadding = 6
        toThank.addAction(UIAction { [weak self] _ in self?.onToThank?() }, for: .touchUpInside)
        let head = UIStackView(arrangedSubviews: [live, heading])
        head.spacing = 7
        head.alignment = .center
        let stack = UIStackView(arrangedSubviews: [head, grid, toThank])
        stack.axis = .vertical
        stack.spacing = 14
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            card.leadingAnchor.constraint(equalTo: sides.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: sides.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            live.widthAnchor.constraint(equalToConstant: 8),
            live.heightAnchor.constraint(equalToConstant: 8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ section: ActivitySection?, toThank count: Int, look: ActivityLook, now: Date) {
        card.backgroundColor = look.surface
        let isLive: Bool
        if case .live? = section?.kind { isLive = true } else { isLive = false }
        live.isHidden = !isLive
        if let section {
            let title = isLive
                ? String(localized: "THIS STREAM SO FAR", comment: "Studio activity overview heading")
                : String(localized: "LAST STREAM", comment: "Studio activity overview heading")
            heading.text = [title, ActivityFormat.sectionSubtitle(section, now: now)?.uppercased()].compactMap { $0 }.dotted
        } else {
            heading.text = String(localized: "NO STREAMS KEPT YET", comment: "Studio activity overview heading")
        }
        let totals = section?.totals ?? ActivityTotals()
        let tiles: [(Int, String, ActivityEntry.Kind)] = [
            (totals.follows, String(localized: "Followers", comment: "Studio activity overview tile"), .follow),
            (totals.subs, String(localized: "Subs", comment: "Studio activity overview tile"), .subscription),
            (totals.gifted, String(localized: "Gifted", comment: "Studio activity overview tile"), .giftBomb),
            (totals.bits, String(localized: "Bits", comment: "Studio activity overview tile"), .cheer),
            (totals.raiders, String(localized: "Raiders", comment: "Studio activity overview tile"), .raid),
        ]
        rebuild {
            grid.show(tiles.map { value, label, kind in ActivityTotalTile(value: value, word: label, tint: ActivityFormat.tint(kind)) })
        }
        toThank.isHidden = count == 0
        var title = AttributedString(count == 1
            ? String(localized: "1 moment to thank", comment: "Studio activity overview button")
            : String(localized: "\(count) moments to thank", comment: "Studio activity overview button"))
        title.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .bold), maximumPointSize: 22)
        toThank.configuration?.attributedTitle = title
        toThank.configuration?.baseForegroundColor = look.accent
        toThank.configuration?.baseBackgroundColor = look.accent
    }

}

/// One number of a channel's or a person's totals over its word, or over two of them on two lines.
@MainActor
final class ActivityTotalTile: UIStackView {
    private let number = UILabel()
    private let word = UILabel()

    /// How large the word is set, 1 being its own size.
    var wordScale: CGFloat = 1 {
        didSet { if wordScale != oldValue { word.font = Self.wordFont(at: wordScale) } }
    }

    /// The width its words have to stand in, which decides on how many lines they do.
    var room: CGFloat {
        get { word.preferredMaxLayoutWidth }
        set { if newValue != room { word.preferredMaxLayoutWidth = newValue } }
    }

    init(value: Int, word title: String, tint: UIColor, size: CGFloat = 24) {
        super.init(frame: .zero)
        number.text = value >= 10_000 ? ShortNumber.text(value) : value.formatted()
        number.font = UIFontMetrics(forTextStyle: .title1).scaledFont(for: .monospacedDigitSystemFont(ofSize: size, weight: .heavy), maximumPointSize: size + 10)
        number.adjustsFontForContentSizeCategory = true
        number.adjustsFontSizeToFitWidth = true
        number.minimumScaleFactor = 0.6
        number.textColor = value > 0 ? tint : StudioPalette.muted.withAlphaComponent(0.6)
        word.text = title
        word.font = Self.wordFont(at: 1)
        word.adjustsFontForContentSizeCategory = true
        word.adjustsFontSizeToFitWidth = true
        word.minimumScaleFactor = 0.7
        word.numberOfLines = 2
        word.textColor = StudioPalette.muted
        for label in [number, word] {
            label.textAlignment = .center
            addArrangedSubview(label)
        }
        axis = .vertical
        spacing = 2
        isAccessibilityElement = true
        accessibilityLabel = "\(value.formatted()) \(title)"
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// How wide it has to be with its words at a size, whole and on two lines at most.
    func width(at scale: CGFloat) -> CGFloat {
        let words = (word.text ?? "").split(separator: " ")
        let lines = (1...max(words.count, 1)).map { first in
            [words.prefix(first), words.dropFirst(first)].map { line in
                (line.joined(separator: " ") as NSString).size(withAttributes: [.font: Self.wordFont(at: scale)]).width.rounded(.up)
            }.max() ?? 0
        }
        return max(number.intrinsicContentSize.width, lines.min() ?? 0)
    }

    private static func wordFont(at scale: CGFloat) -> UIFont {
        UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11 * scale, weight: .semibold), maximumPointSize: 16 * scale)
    }
}

/// Numbers in a row, each over its word. They stand in equal columns while every word fits its own, and as wide as their words
/// where one does not, so "Seguidores" has the room that "Bits" leaves over. Where that is too narrow still, all the words get
/// smaller together and the numbers keep their size. Large letters put them on two lines.
@MainActor
final class ActivityTotalsRow: UIStackView {
    private static let smallestWords: CGFloat = 0.7
    private static let columnSpacing: CGFloat = 6
    private var tiles: [ActivityTotalTile] = []

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 14
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (row: ActivityTotalsRow, _) in row.arrange() }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ tiles: [ActivityTotalTile]) {
        self.tiles = tiles
        arrange()
    }

    private func arrange() {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        let columns = traitCollection.stacksRows && tiles.count > 3 ? (tiles.count + 1) / 2 : max(tiles.count, 1)
        for start in stride(from: 0, to: tiles.count, by: columns) {
            let line = UIStackView(arrangedSubviews: Array(tiles[start..<min(start + columns, tiles.count)]))
            while line.arrangedSubviews.count < columns { line.addArrangedSubview(UIView()) }
            line.distribution = .fillEqually
            line.alignment = .top
            line.spacing = Self.columnSpacing
            addArrangedSubview(line)
        }
    }

    override func layoutSubviews() {
        fitWords()
        super.layoutSubviews()
    }

    private func fitWords() {
        let lines = arrangedSubviews.compactMap { $0 as? UIStackView }
        guard bounds.width > 0, let columns = lines.first?.arrangedSubviews.count, columns > 0 else { return }
        let room = bounds.width - Self.columnSpacing * CGFloat(columns - 1)
        let widest = tiles.map { $0.width(at: 1) }.max() ?? 0
        let wanted: UIStackView.Distribution = widest <= room / CGFloat(columns) ? .fillEqually : .equalSpacing
        for line in lines where line.distribution != wanted { line.distribution = wanted }
        var scale: CGFloat = 1
        while scale > Self.smallestWords, lines.contains(where: { Self.width(of: $0, at: scale) > room }) { scale -= 0.02 }
        for tile in tiles {
            tile.wordScale = scale
            tile.room = wanted == .fillEqually ? room / CGFloat(columns) : tile.width(at: scale)
        }
    }

    private static func width(of line: UIStackView, at scale: CGFloat) -> CGFloat {
        line.arrangedSubviews.reduce(0) { $0 + (($1 as? ActivityTotalTile)?.width(at: scale) ?? 0) }
    }
}

private extension UICollectionViewCell {
    /// Builds parts of a row anew and sets them in place at once. A row shown again during an animated update would
    /// otherwise draw them growing out of a corner, square until their edges have turned round.
    func rebuild(_ build: () -> Void) {
        UIView.performWithoutAnimation {
            build()
            contentView.layoutIfNeeded()
        }
    }
}

/// The channel's regulars of the last thirty days, biggest givers first, each a tap from their story.
final class ActivityRegularsCell: MarginedListCell {
    var onSelect: ((String) -> Void)?
    private let heading = UILabel()
    private let scroll = UIScrollView()
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .clear
        backgroundConfiguration = background
        heading.text = String(localized: "YOUR REGULARS · LAST 30 DAYS", comment: "Studio activity, the regulars strip heading")
        heading.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 12, weight: .heavy), maximumPointSize: 18)
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = StudioPalette.muted
        heading.numberOfLines = 0
        heading.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.clipsToBounds = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 10
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(heading)
        contentView.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            heading.leadingAnchor.constraint(equalTo: sides.leadingAnchor, constant: 4),
            heading.trailingAnchor.constraint(equalTo: sides.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ people: [ActivityPerson], isSample: Bool, look: ActivityLook) {
        rebuild {
            stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for (rank, person) in people.enumerated() {
                stack.addArrangedSubview(chip(person, rank: rank + 1, member: ActivityMembers.look(for: person.userID, isSample: isSample), look: look))
            }
        }
    }

    private func chip(_ person: ActivityPerson, rank: Int, member: SupporterDirectory.Look?, look: ActivityLook) -> UIView {
        let control = UIControl()
        control.backgroundColor = look.surface
        control.layer.cornerRadius = 16
        control.layer.cornerCurve = .continuous
        control.layer.borderWidth = 1
        control.layer.borderColor = (member?.color.color.withAlphaComponent(0.7) ?? StudioPalette.line).cgColor
        let avatar = ActivityAvatarView(size: 34)
        avatar.show(name: person.userName, symbol: nil, tint: ActivityAvatarView.steadyTint(for: person.userName), member: member?.color.color)
        let name = UILabel()
        name.text = person.userName
        name.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .bold), maximumPointSize: 20)
        name.adjustsFontForContentSizeCategory = true
        name.textColor = member?.color.color ?? StudioPalette.text
        let summary = UILabel()
        summary.text = Self.summary(person)
        summary.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .medium), maximumPointSize: 18)
        summary.adjustsFontForContentSizeCategory = true
        summary.textColor = StudioPalette.muted
        let medal = UILabel()
        medal.text = "\(rank)"
        medal.font = .monospacedDigitSystemFont(ofSize: 11, weight: .heavy)
        medal.textColor = rank == 1 ? look.accent : StudioPalette.muted
        let text = UIStackView(arrangedSubviews: [name, summary])
        text.axis = .vertical
        text.spacing = 1
        let row = UIStackView(arrangedSubviews: [avatar, text, medal])
        row.spacing = 10
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: control.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: control.bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: control.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: control.trailingAnchor, constant: -12),
        ])
        let id = person.userID
        control.addAction(UIAction { [weak self] _ in self?.onSelect?(id) }, for: .touchUpInside)
        control.isAccessibilityElement = true
        control.accessibilityTraits = .button
        control.accessibilityLabel = "\(person.userName), \(Self.summary(person))"
        return control
    }

    /// The person's biggest givings in a few words: "10 gifted · 1,000 bits".
    static func summary(_ person: ActivityPerson) -> String {
        var parts: [String] = []
        if person.gifted > 0 { parts.append(String(localized: "\(person.gifted) gifted", comment: "Studio activity, a regular's summary")) }
        if person.bits > 0 { parts.append(String(localized: "\(person.bits) bits", comment: "Studio activity, a regular's summary")) }
        if person.subscribedMonths > 0 { parts.append(String(localized: "\(person.subscribedMonths) mo sub", comment: "Studio activity, a regular's summary: months subscribed")) }
        if person.raids > 0 { parts.append(String(localized: "raided", comment: "Studio activity, a regular's summary")) }
        return parts.prefix(2).dotted
    }
}

/// Where the page offers to wear a Founding Member look: one quiet card, closed for two weeks with its button.
final class ActivityLookCardCell: MarginedListCell {
    var onTry: (() -> Void)?
    var onClose: (() -> Void)?
    private let card = UIView()
    private let flames = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .clear
        backgroundConfiguration = background
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = SupporterAccent.violet.color.withAlphaComponent(0.55).cgColor
        card.backgroundColor = UIColor(red: 0.09, green: 0.06, blue: 0.14, alpha: 1)
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        flames.spacing = -6
        for accent in [SupporterAccent.ember, .rose, .violet, .ocean, .mint] {
            let flame = UIImageView(image: UIImage(systemName: "flame.fill"))
            flame.tintColor = accent.color
            flame.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .bold)
            flames.addArrangedSubview(flame)
        }
        let title = UILabel()
        title.text = String(localized: "Make this page yours", comment: "Studio activity, the Founding Member card's title")
        title.font = .heading(.headline, size: 17, weight: .bold, most: 26)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = StudioPalette.text
        title.numberOfLines = 0
        let body = UILabel()
        body.text = String(localized: "Founding Members dress Embr in their own theme, color and chat font, and this page wears it too. Try one on here today. Only you see it.", comment: "Studio activity, the Founding Member card")
        body.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14), maximumPointSize: 22)
        body.adjustsFontForContentSizeCategory = true
        body.textColor = StudioPalette.muted
        body.numberOfLines = 0
        var tryConfiguration = UIButton.Configuration.filled()
        tryConfiguration.cornerStyle = .capsule
        tryConfiguration.baseBackgroundColor = SupporterAccent.violet.color
        tryConfiguration.baseForegroundColor = .white
        tryConfiguration.image = UIImage(systemName: "paintbrush.pointed.fill")
        tryConfiguration.imagePadding = 6
        var tryTitle = AttributedString(String(localized: "Try a Look", comment: "Studio activity, opens the fitting room"))
        tryTitle.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .bold), maximumPointSize: 22)
        tryConfiguration.attributedTitle = tryTitle
        let tryButton = UIButton(configuration: tryConfiguration)
        tryButton.addAction(UIAction { [weak self] _ in self?.onTry?() }, for: .touchUpInside)
        let close = UIButton(configuration: .plain())
        close.configuration?.image = UIImage(systemName: "xmark")
        close.configuration?.baseForegroundColor = StudioPalette.muted
        close.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        close.accessibilityLabel = String(localized: "Not now", comment: "Studio activity, closes the Founding Member card")
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        let top = UIStackView(arrangedSubviews: [flames, UIView(), close])
        top.alignment = .center
        let buttonRow = UIStackView(arrangedSubviews: [tryButton, UIView()])
        let stack = UIStackView(arrangedSubviews: [top, title, body, buttonRow])
        stack.axis = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(14, after: body)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            card.leadingAnchor.constraint(equalTo: sides.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: sides.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A stretch's heading: which stream or day, its length, its totals and a button to thank everyone in it at once.
final class ActivitySectionHeaderView: UICollectionReusableView {
    var onThankAll: (() -> Void)?
    private let live = UIView()
    private let title = UILabel()
    private let subtitle = UILabel()
    private let totals = UILabel()
    private let thankAll = UIButton(configuration: .tinted())
    private let row = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        live.backgroundColor = StudioPalette.live
        live.layer.cornerRadius = 4
        live.translatesAutoresizingMaskIntoConstraints = false
        title.font = .heading(.title3, size: 20, weight: .heavy, most: 30)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = StudioPalette.text
        title.numberOfLines = 0
        subtitle.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .medium), maximumPointSize: 20)
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = StudioPalette.muted
        subtitle.numberOfLines = 0
        totals.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .semibold), maximumPointSize: 20)
        totals.adjustsFontForContentSizeCategory = true
        totals.numberOfLines = 0
        thankAll.configuration?.cornerStyle = .capsule
        thankAll.setContentHuggingPriority(.required, for: .horizontal)
        thankAll.setContentCompressionResistancePriority(.required, for: .horizontal)
        thankAll.addAction(UIAction { [weak self] _ in self?.onThankAll?() }, for: .touchUpInside)
        let titleRow = UIStackView(arrangedSubviews: [live, title])
        titleRow.spacing = 8
        titleRow.alignment = .center
        let text = UIStackView(arrangedSubviews: [titleRow, subtitle, totals])
        text.axis = .vertical
        text.spacing = 3
        row.addArrangedSubview(text)
        row.addArrangedSubview(thankAll)
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        arrange()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (header: ActivitySectionHeaderView, _) in header.arrange() }
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            live.widthAnchor.constraint(equalToConstant: 8),
            live.heightAnchor.constraint(equalToConstant: 8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The button stands beside the stretch's facts, and under them where large letters need the whole line.
    private func arrange() {
        row.axis = traitCollection.stacksRows ? .vertical : .horizontal
        row.alignment = traitCollection.stacksRows ? .leading : .center
    }

    func show(_ section: ActivitySection, look: ActivityLook, now: Date) {
        arrange()
        if case .live = section.kind { live.isHidden = false } else { live.isHidden = true }
        title.text = ActivityFormat.sectionTitle(section, now: now)
        subtitle.text = ActivityFormat.sectionSubtitle(section, now: now)
        subtitle.isHidden = subtitle.text == nil
        let line = ActivityFormat.totals(section.totals)
        totals.text = line
        totals.textColor = look.accent
        totals.isHidden = line.isEmpty
        let count = section.unthanked.count
        thankAll.isHidden = count < 2
        var label = AttributedString(String(localized: "Thank All \(count)", comment: "Studio activity, thanks everyone in a stream at once"))
        label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .bold), maximumPointSize: 18)
        thankAll.configuration?.attributedTitle = label
        thankAll.configuration?.baseForegroundColor = look.accent
        thankAll.configuration?.baseBackgroundColor = look.accent
        accessibilityElements = nil
    }
}
