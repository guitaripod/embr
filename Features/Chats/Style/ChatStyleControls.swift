import UIKit
import EmbrCore
import MidgarCore

/// Every part of a chat style as controls: the templates on their shelves, then each part by hand (page, the
/// capsule with the chat's name, pattern, name colors, typeface, what stands between a name and its message, bubbles and glow), then the text size and spacing. It
/// shows a style and reports each change; the sheet decides what the change does.
///
/// Like the fitting room's look controls, they are built a little each frame, within a few milliseconds, since together
/// they are some ninety controls and eighteen drawn templates: built at once they held an iPhone XS's main thread for
/// about 45 ms as the sheet began to rise.
final class ChatStyleControls: UIStackView {
    var onChange: ((ChatStyle) -> Void)?

    private enum Section: CaseIterable {
        case shelves
        case page
        case capsule
        case capsuleParts
        case pattern
        case names
        case typeface
        case separator
        case switches
        case text
    }

    /// How long one frame may spend building, so the sheet keeps moving on a 60 Hz iPhone while it fills.
    private static let frameBudget: Duration = .milliseconds(5)

    private var unbuilt: [() -> Void] = []
    private var buildSteps: CADisplayLink?
    private var style = ChatStyle.plain
    private var cards: [String: ChatStyleCard] = [:]
    private var pageButtons: [(ChatStyle, UIButton)] = []
    private var patternButtons: [ChatStyle.Pattern: UIButton] = [:]
    private var paletteButtons: [NamePalette: UIButton] = [:]
    private var typefaceButtons: [ChatStyle.Typeface: UIButton] = [:]
    private var separatorButtons: [ChatStyle.Separator: UIButton] = [:]
    private let capsulePicker = ChatCapsulePicker()
    private let capsuleStrength = UISegmentedControl()
    private var capsuleColorButtons: [(NamePalette?, UIButton)] = []
    /// The parts of a capsule there is nothing to set on until it has an effect.
    private let capsuleParts = UIStackView()
    private let bubbles = UISwitch()
    private let glow = UISwitch()
    private let textSize = UISegmentedControl()
    private let density = UISegmentedControl()
    private static let plainCard = "embr"

    /// The pages a chat can take: the app's own, then each template's.
    private static let pages: [ChatStyle] = [.plain] + ChatStyle.templates.map(\.style)

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .vertical
        spacing = 10
        unbuilt = Section.allCases.flatMap(steps(for:))
        let steps = CADisplayLink(target: self, selector: #selector(buildOnFrame))
        steps.preferredFrameRateRange = MidgarFrameRate.follow.range()
        steps.add(to: .main, forMode: .common)
        buildSteps = steps
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            for button in self.typefaceButtons.values { button.setNeedsUpdateConfiguration() }
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func buildOnFrame() {
        let began = ContinuousClock.now
        repeat {
            unbuilt.removeFirst()()
        } while !unbuilt.isEmpty && began.duration(to: .now) < Self.frameBudget
        finishStep()
    }

    /// Builds everything still waiting, for a screenshot or a test that cannot wait for the frames.
    func buildAll() {
        while !unbuilt.isEmpty { unbuilt.removeFirst()() }
        finishStep()
    }

    private func finishStep() {
        show(style)
        guard unbuilt.isEmpty, let steps = buildSteps else { return }
        steps.invalidate()
        buildSteps = nil
        revealSelectedCard()
    }

    /// Scrolls the worn template's shelf to it once the shelves are built, so a chat opens on the look it wears.
    private func revealSelectedCard() {
        guard let card = cards.values.first(where: \.isSelected), let shelf = card.superview?.superview as? UIScrollView else { return }
        shelf.layoutIfNeeded()
        let frame = card.convert(card.bounds, to: shelf).insetBy(dx: -20, dy: 0)
        shelf.scrollRectToVisible(frame, animated: false)
    }

    /// A section as steps small enough to share frames: each template's card is a step of its own.
    private func steps(for section: Section) -> [() -> Void] {
        guard section == .shelves else { return [{ [unowned self] in self.build(section) }] }
        return ChatStyle.Template.Collection.allCases.flatMap { collection -> [() -> Void] in
            let row = UIStackView()
            let header: () -> Void = { [unowned self] in
                self.addHeader(collection.title, top: collection == .sweet ? 0 : 18)
                self.addArrangedSubview(self.scrollingRow(row, spacing: 12))
                if collection == .calm { row.addArrangedSubview(self.plainCard()) }
            }
            let cards = ChatStyle.templates.filter { $0.collection == collection }.map { template -> () -> Void in
                { [unowned self] in row.addArrangedSubview(self.card(for: template)) }
            }
            return [header] + cards
        }
    }

    private func build(_ section: Section) {
        switch section {
        case .shelves:
            break
        case .page:
            addHeader(String(localized: "Make It Yours", comment: "Chat style section: change each part by hand"), top: 30, large: true)
            addHeader(String(localized: "Background", comment: "Chat style part"), top: 4)
            addArrangedSubview(scrollingRow(Self.pages.map(pageButton(for:)), spacing: 10))
        case .capsule:
            addHeader(String(localized: "Capsule", comment: "Chat style part: the rounded button with the chat's name at the top of the Chats tab"), top: 14)
            capsulePicker.onPick = { [weak self] effect in self?.change { $0.capsule.effect = effect } }
            setCustomSpacing(12, after: arrangedSubviews[arrangedSubviews.count - 1])
            addArrangedSubview(capsulePicker)
        case .capsuleParts:
            buildCapsuleParts()
        case .pattern:
            addHeader(String(localized: "Pattern", comment: "Chat style part"), top: 14)
            addArrangedSubview(scrollingRow(ChatStyle.Pattern.allCases.map(patternButton(for:)), spacing: 8))
        case .names:
            addHeader(String(localized: "Name Colors", comment: "Chat style part"), top: 14)
            addArrangedSubview(scrollingRow(NamePalette.allCases.map(paletteButton(for:)), spacing: 8))
        case .typeface:
            addHeader(String(localized: "Chat Font"), top: 14)
            addArrangedSubview(scrollingRow(ChatStyle.Typeface.allCases.map(typefaceButton(for:)), spacing: 8))
        case .separator:
            addHeader(String(localized: "After Names", comment: "Chat style part: the mark between a name and its message"), top: 14)
            addArrangedSubview(scrollingRow(ChatStyle.Separator.allCases.map(separatorButton(for:)), spacing: 8))
        case .switches:
            if let last = arrangedSubviews.last { setCustomSpacing(18, after: last) }
            addArrangedSubview(switchRow(String(localized: "Bubbles", comment: "Chat style part: a rounded card behind each message"), bubbles) { $0.bubbles = $1 })
            addArrangedSubview(switchRow(String(localized: "Glowing Names", comment: "Chat style part"), glow) { $0.nameGlow = $1 })
        case .text:
            addHeader(String(localized: "Text", comment: "Chat style section: size and spacing"), top: 30, large: true)
            let formatter = NumberFormatter()
            formatter.numberStyle = .percent
            for (index, scale) in ChatStyle.textScales.enumerated() {
                textSize.insertSegment(withTitle: formatter.string(from: NSNumber(value: scale)), at: index, animated: false)
            }
            textSize.accessibilityLabel = String(localized: "Text Size")
            textSize.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let scale = ChatStyle.textScales[self.textSize.selectedSegmentIndex]
                self.change { $0.textScale = scale }
            }, for: .valueChanged)
            addHeader(String(localized: "Text Size"), top: 4)
            addArrangedSubview(textSize)
            for (index, value) in ChatStyle.Density.allCases.enumerated() {
                density.insertSegment(withTitle: value.title, at: index, animated: false)
            }
            density.accessibilityLabel = String(localized: "Spacing", comment: "Chat style part: how close messages sit")
            density.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let value = ChatStyle.Density.allCases[self.density.selectedSegmentIndex]
                self.change { $0.density = value }
            }, for: .valueChanged)
            addHeader(String(localized: "Spacing", comment: "Chat style part: how close messages sit"), top: 14)
            addArrangedSubview(density)
            addFootnote(String(localized: "Text size and spacing are kept for this chat on any plan."))
        }
    }

    func show(_ style: ChatStyle) {
        self.style = style
        let tint = tintColor ?? Theme.accent
        let selectedCard = style.hasLooks ? style.template : Self.plainCard
        for (id, card) in cards { card.isSelected = id == selectedCard }
        for (page, button) in pageButtons {
            Self.select(swatch: button, page.page == style.page && page.pageEnd == style.pageEnd, tint: tint)
        }
        for (pattern, button) in patternButtons { Self.select(chip: button, pattern == style.pattern, tint: tint) }
        for (palette, button) in paletteButtons { Self.select(chip: button, palette == style.names, tint: tint) }
        for (typeface, button) in typefaceButtons { Self.select(chip: button, typeface == style.typeface, tint: tint) }
        for (separator, button) in separatorButtons { Self.select(chip: button, separator == style.separator, tint: tint) }
        capsulePicker.show(style)
        let plays = style.capsule.effect != .none
        if capsuleParts.isHidden == plays { capsuleParts.isHidden = !plays }
        capsuleStrength.selectedSegmentIndex = ChatCapsule.Strength.allCases.firstIndex(of: style.capsule.strength) ?? 1
        for (colors, button) in capsuleColorButtons { Self.select(chip: button, colors == style.capsule.colors, tint: tint) }
        bubbles.isOn = style.bubbles
        glow.isOn = style.nameGlow
        bubbles.onTintColor = tint
        glow.onTintColor = tint
        textSize.selectedSegmentIndex = ChatStyle.textScales.firstIndex(of: style.textScale) ?? 1
        density.selectedSegmentIndex = ChatStyle.Density.allCases.firstIndex(of: style.density) ?? 1
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        show(style)
    }

    /// Changes one part by hand: the style is no longer its template's.
    private func change(_ edit: (inout ChatStyle) -> Void) {
        var next = style
        edit(&next)
        if next.withoutFreeParts != style.withoutFreeParts { next.template = nil }
        guard next != style else { return }
        Haptics.selection()
        show(next)
        onChange?(next)
    }

    private func pick(_ next: ChatStyle) {
        guard next != style else { return }
        Haptics.selection()
        show(next)
        onChange?(next)
    }

    private func card(for template: ChatStyle.Template) -> ChatStyleCard {
        let card = ChatStyleCard(style: template.style, title: template.title)
        card.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.pick(self.style.wearing(template))
        }, for: .touchUpInside)
        cards[template.id] = card
        return card
    }

    private func plainCard() -> ChatStyleCard {
        let card = ChatStyleCard(style: .plain, title: String(localized: "Embr", comment: "Chat style name: the app's own look"))
        card.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.pick(self.style.freeParts)
        }, for: .touchUpInside)
        cards[Self.plainCard] = card
        return card
    }

    private func pageButton(for page: ChatStyle) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = Self.pageSwatch(page)
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)
        configuration.background.cornerRadius = 22
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = page.page == nil
            ? String(localized: "Embr", comment: "Chat style name: the app's own look")
            : ChatStyle.template(id: page.template)?.title
        button.addAction(UIAction { [weak self] _ in self?.change { $0 = $0.withBackdrop(of: page) } }, for: .primaryActionTriggered)
        pageButtons.append((page, button))
        return button
    }

    /// How strongly the capsule's effect plays, and in which colors.
    private func buildCapsuleParts() {
        for (index, strength) in ChatCapsule.Strength.allCases.enumerated() {
            capsuleStrength.insertSegment(withTitle: strength.title, at: index, animated: false)
        }
        capsuleStrength.accessibilityLabel = String(localized: "Effect Strength", comment: "Chat style part: how strongly the capsule's effect shows")
        capsuleStrength.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let strength = ChatCapsule.Strength.allCases[self.capsuleStrength.selectedSegmentIndex]
            self.change { $0.capsule.strength = strength }
        }, for: .valueChanged)
        let palettes: [NamePalette?] = [nil] + NamePalette.allCases.filter { !$0.colors.isEmpty }
        capsuleColorButtons = palettes.map { palette in
            let title = palette?.title ?? String(localized: "Same as Names", comment: "Capsule colors: those the names in the chat take")
            let button = Self.chip(title: title, image: palette.map(Self.paletteDots))
            button.addAction(UIAction { [weak self] _ in self?.change { $0.capsule.colors = palette } }, for: .primaryActionTriggered)
            return (palette, button)
        }
        capsuleParts.axis = .vertical
        capsuleParts.spacing = 12
        capsuleParts.addArrangedSubview(capsuleStrength)
        capsuleParts.addArrangedSubview(scrollingRow(capsuleColorButtons.map(\.1), spacing: 8))
        if let last = arrangedSubviews.last { setCustomSpacing(16, after: last) }
        addArrangedSubview(capsuleParts)
    }

    private func patternButton(for pattern: ChatStyle.Pattern) -> UIButton {
        let button = Self.chip(title: nil, image: UIImage(systemName: pattern.chipSymbol))
        button.accessibilityLabel = pattern.title
        button.addAction(UIAction { [weak self] _ in self?.change { $0.pattern = pattern } }, for: .primaryActionTriggered)
        patternButtons[pattern] = button
        return button
    }

    private func paletteButton(for palette: NamePalette) -> UIButton {
        let button = Self.chip(title: palette.title, image: Self.paletteDots(palette))
        button.addAction(UIAction { [weak self] _ in self?.change { $0.names = palette } }, for: .primaryActionTriggered)
        paletteButtons[palette] = button
        return button
    }

    private func typefaceButton(for typeface: ChatStyle.Typeface) -> UIButton {
        let font = SupporterChatFont(rawValue: typeface.rawValue) ?? .standard
        let button = Self.chip(title: font.title, chatFont: font)
        button.addAction(UIAction { [weak self] _ in self?.change { $0.typeface = typeface } }, for: .primaryActionTriggered)
        typefaceButtons[typeface] = button
        return button
    }

    private func separatorButton(for separator: ChatStyle.Separator) -> UIButton {
        let button = Self.chip(title: separator.text.trimmingCharacters(in: .whitespaces))
        button.accessibilityLabel = separator.title
        button.addAction(UIAction { [weak self] _ in self?.change { $0.separator = separator } }, for: .primaryActionTriggered)
        separatorButtons[separator] = button
        return button
    }

    private func switchRow(_ title: String, _ toggle: UISwitch, set: @escaping (inout ChatStyle, Bool) -> Void) -> UIView {
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        toggle.accessibilityLabel = title
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let toggle else { return }
            self?.change { set(&$0, toggle.isOn) }
        }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [label, toggle])
        row.alignment = .center
        row.spacing = 12
        return row
    }

    private func addHeader(_ title: String, top: CGFloat, large: Bool = false) {
        let header = UILabel()
        header.text = title
        header.font = .preferredFont(forTextStyle: large ? .title3 : .headline).withWeight(large ? .bold : .semibold)
        header.adjustsFontForContentSizeCategory = true
        header.accessibilityTraits = .header
        header.numberOfLines = 0
        if let last = arrangedSubviews.last { setCustomSpacing(top, after: last) }
        addArrangedSubview(header)
    }

    private func addFootnote(_ text: String) {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.secondaryText
        label.numberOfLines = 0
        addArrangedSubview(label)
    }

    private func scrollingRow(_ views: [UIView], spacing: CGFloat) -> UIView {
        scrollingRow(UIStackView(arrangedSubviews: views), spacing: spacing)
    }

    private func scrollingRow(_ row: UIStackView, spacing: CGFloat) -> UIView {
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = spacing
        row.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.clipsToBounds = false
        scroll.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        scroll.heightAnchor.constraint(greaterThanOrEqualTo: row.heightAnchor).isActive = true
        return scroll
    }

    /// A pill button as wide as its name, which a stack leaves it only when the name keeps to one line.
    private static func chip(title: String?, image: UIImage? = nil, chatFont: SupporterChatFont? = nil) -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.title = title
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.image = image
        configuration.imagePadding = 6
        configuration.cornerStyle = .capsule
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var updated = attributes
            let size = UIFont.preferredFont(forTextStyle: .subheadline).pointSize
            updated.font = chatFont?.font(ofSize: size, weight: .semibold) ?? .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
            return updated
        }
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = title
        return button
    }

    /// A page's color as a circle, its gradient's two ends as the two halves; the app's own page as Embr's flame.
    private static func pageSwatch(_ page: ChatStyle) -> UIImage {
        let size = CGSize(width: 32, height: 32)
        guard let top = page.page else {
            let flame = UIImage(systemName: "flame.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30))
            return flame?.withTintColor(SupporterAccent.violet.color, renderingMode: .alwaysOriginal) ?? UIImage()
        }
        return UIGraphicsImageRenderer(size: size).image { context in
            let circle = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5))
            circle.addClip()
            top.uiColor.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            (page.pageEnd ?? top).uiColor.setFill()
            UIBezierPath(rect: CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2)).fill()
            (page.patternInk ?? page.text ?? top).uiColor.withAlphaComponent(0.9).setFill()
            UIBezierPath(ovalIn: CGRect(x: size.width / 2 - 3.5, y: size.height / 2 - 3.5, width: 7, height: 7)).fill()
            UIColor.separator.setStroke()
            circle.lineWidth = 1
            circle.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }

    /// A palette's first colors as a row of dots; Twitch's as its own rainbow of chat colors.
    private static func paletteDots(_ palette: NamePalette) -> UIImage {
        let colors = palette.colors.isEmpty
            ? [0xFF4500, 0x1E90FF, 0x00FF7F, 0xDAA520].map { ChatStyle.Ink(UInt32($0)) }
            : Array(palette.colors.prefix(4))
        let dot: CGFloat = 9
        let size = CGSize(width: dot * CGFloat(colors.count) + 2 * CGFloat(colors.count - 1), height: dot)
        return UIGraphicsImageRenderer(size: size).image { _ in
            for (index, color) in colors.enumerated() {
                color.uiColor.setFill()
                UIBezierPath(ovalIn: CGRect(x: CGFloat(index) * (dot + 2), y: 0, width: dot, height: dot)).fill()
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    private static func select(chip button: UIButton, _ selected: Bool, tint: UIColor) {
        button.configuration?.baseBackgroundColor = selected ? tint : nil
        button.configuration?.baseForegroundColor = selected ? Self.onColor(tint) : nil
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }

    private static func select(swatch button: UIButton, _ selected: Bool, tint: UIColor) {
        button.configuration?.background.strokeColor = selected ? tint : .clear
        button.configuration?.background.strokeWidth = selected ? 2.5 : 0
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }

    /// Black or white, whichever reads on the given fill.
    static func onColor(_ fill: UIColor) -> UIColor {
        ChatStyle.Ink(fill).luminance > 0.45 ? .black : .white
    }
}

extension ChatStyle {
    /// The style without its text size and spacing, to tell a hand change of a look from one of the free parts.
    var withoutFreeParts: ChatStyle {
        var looks = self
        looks.textScale = 1
        looks.density = .standard
        return looks
    }
}
