import EmbrCore
import MidgarCore
import UIKit

/// Every part of how subtitles look, as controls: the text size and the place on the picture, which are everyone's, the
/// presets on their shelves, then each part by hand. It shows a look and reports each change; the sheet decides what the
/// change does. Built a little each frame, as the chat beam's and the chat styles' controls are, so the sheet keeps
/// moving while it fills.
final class SubtitleLookControls: UIStackView {
    var onChange: ((SubtitleLook) -> Void)?
    var onScale: ((Double) -> Void)?
    var onPlace: ((_ atTop: Bool) -> Void)?

    private static let frameBudget: Duration = .milliseconds(5)
    private static let cardSize = CGSize(width: 124, height: 70)
    private static let cardInset: CGFloat = 4

    private var unbuilt: [() -> Void] = []
    private var buildSteps: CADisplayLink?
    private var look = SubtitleLook.standard
    private var scale = 1.0
    private var atTop = false
    private let size = UISlider()
    private let place = UISegmentedControl()
    private var cards: [String: UIButton] = [:]
    private var typefaces: [ChatStyle.Typeface: UIButton] = [:]
    private var backings: [SubtitleLook.Backing: UIButton] = [:]
    private var edges: [SubtitleLook.Edge: UIButton] = [:]
    private var marks: [SubtitleLook.Mark: UIButton] = [:]
    private let strength = UISlider()
    private var strengthRow = UIView()
    private let glows = UISwitch()
    private let followsWords = UISwitch()
    private var wells: [(well: UIColorWell, column: UIView, ink: (SubtitleLook) -> SubtitleLook.Ink?)] = []
    private let sample = ReadAloudSample()
    private let resetButton = UIButton(configuration: .gray())
    /// What the purchase under the controls holds, said once at their end.
    private let footnote = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .vertical
        spacing = 10
        let shelves = SubtitleLook.shelves.flatMap { shelf, looks -> [() -> Void] in
            let row = UIStackView()
            return [{ [unowned self] in self.addShelf(shelf, row) }] + looks.map { look in { [unowned self] in row.addArrangedSubview(self.card(for: look)) } }
        }
        unbuilt = [buildFreeParts] + shelves + [buildLetters, buildBacking, buildMotion, buildColors, buildMark, buildReset]
        let steps = CADisplayLink(target: self, selector: #selector(buildOnFrame))
        steps.preferredFrameRateRange = MidgarFrameRate.follow.range()
        steps.add(to: .main, forMode: .common)
        buildSteps = steps
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            for button in self.typefaces.values { button.setNeedsUpdateConfiguration() }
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

    /// Builds everything still waiting, for a screenshot that cannot wait for the frames.
    func buildAll() {
        while !unbuilt.isEmpty { unbuilt.removeFirst()() }
        finishStep()
    }

    private func finishStep() {
        render()
        guard unbuilt.isEmpty, let steps = buildSteps else { return }
        steps.invalidate()
        buildSteps = nil
        revealChosenCard()
    }

    /// Scrolls the chosen preset's shelf so its card is in view.
    private func revealChosenCard() {
        guard let id = look.template, let card = cards[id], let shelf = card.superview?.superview as? UIScrollView else { return }
        layoutIfNeeded()
        shelf.scrollRectToVisible(card.frame.insetBy(dx: -16, dy: 0), animated: false)
    }

    func show(_ look: SubtitleLook, scale: Double, atTop: Bool) {
        self.look = look
        self.scale = scale
        self.atTop = atTop
        render()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        render()
    }

    private func render() {
        let tint = tintColor ?? Theme.accent
        size.value = Float(scale)
        place.selectedSegmentIndex = atTop ? 1 : 0
        for (id, card) in cards { Self.select(card: card, id == look.template, tint: tint) }
        for (typeface, button) in typefaces { Self.select(chip: button, typeface == look.typeface, tint: tint) }
        for (backing, button) in backings { Self.select(chip: button, backing == look.backing, tint: tint) }
        for (edge, button) in edges { Self.select(chip: button, edge == look.edge, tint: tint) }
        for (mark, button) in marks { Self.select(chip: button, mark == look.mark, tint: tint) }
        strength.value = Float(look.strength)
        strengthRow.isHidden = look.backing == .none
        glows.isOn = look.glow != nil
        followsWords.isOn = look.followsWords
        for slider in [size, strength] { slider.minimumTrackTintColor = tint }
        for toggle in [glows, followsWords] { toggle.onTintColor = tint }
        for (well, column, ink) in wells {
            let color = ink(look)
            column.isHidden = color == nil
            if let color, well.selectedColor.map({ SubtitleLook.Ink($0) }) != color { well.selectedColor = color.uiColor }
        }
        sample.show(look.mark)
        resetButton.isEnabled = !look.isStandard
    }

    /// Says something under the last control, or nothing for nil.
    func setFootnote(_ text: String?) {
        footnote.text = text
        footnote.isHidden = text == nil
    }

    private func change(_ edit: (inout SubtitleLook) -> Void) {
        let next = look.changed(edit)
        guard next != look else { return }
        look = next
        render()
        onChange?(next)
    }

    private func pick(_ next: SubtitleLook) {
        guard next != look else { return }
        Haptics.selection()
        look = next
        render()
        onChange?(next)
    }

    private func buildFreeParts() {
        addHeader(String(localized: "Text Size"), top: 0)
        size.minimumValue = Float(SubtitlePreferences.scales.lowerBound)
        size.maximumValue = Float(SubtitlePreferences.scales.upperBound)
        size.minimumValueImage = UIImage(systemName: "textformat.size.smaller")
        size.maximumValueImage = UIImage(systemName: "textformat.size.larger")
        size.accessibilityLabel = String(localized: "Text Size")
        size.addAction(UIAction { [weak self] _ in self?.sizeMoved() }, for: .valueChanged)
        addArrangedSubview(size)
        for (index, title) in [String(localized: "At the Bottom", comment: "Where subtitles stand on the picture"), String(localized: "At the Top", comment: "Where subtitles stand on the picture")].enumerated() {
            place.insertSegment(withTitle: title, at: index, animated: false)
        }
        place.accessibilityLabel = String(localized: "Position", comment: "Where subtitles stand on the picture")
        place.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            self.onPlace?(self.place.selectedSegmentIndex == 1)
        }, for: .valueChanged)
        addArrangedSubview(place)
    }

    /// Steps of a twentieth, with a tick at the standard size, which holds the thumb for a moment.
    private func sizeMoved() {
        var next = (Double(size.value) * 20).rounded() / 20
        if abs(Double(size.value) - 1) < 0.04 { next = 1 }
        guard next != scale else { return }
        if next == 1 { Haptics.selection() }
        scale = next
        onScale?(next)
    }

    private func addShelf(_ shelf: SubtitleLook.Shelf, _ row: UIStackView) {
        addHeader(shelf.title, top: shelf == SubtitleLook.Shelf.allCases.first ? 24 : 14)
        addArrangedSubview(scrollingRow(row, spacing: 6, outset: Self.cardInset))
    }

    private func card(for look: SubtitleLook) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = Self.picture(of: look)
        configuration.contentInsets = NSDirectionalEdgeInsets(top: Self.cardInset, leading: Self.cardInset, bottom: Self.cardInset, trailing: Self.cardInset)
        configuration.background.cornerRadius = 16
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = look.title
        button.addAction(UIAction { [weak self] _ in self?.pick(look) }, for: .primaryActionTriggered)
        if let id = look.template { cards[id] = button }
        return button
    }

    private func buildLetters() {
        addHeader(String(localized: "Make It Yours"), top: 30, large: true)
        addHeader(String(localized: "Font", comment: "Subtitle look part"), top: 4)
        addArrangedSubview(scrollingRow(UIStackView(arrangedSubviews: ChatStyle.Typeface.allCases.map { typeface in
            let font = SupporterChatFont(rawValue: typeface.rawValue) ?? .standard
            let button = Self.chip(title: font.title, font: font)
            button.addAction(UIAction { [weak self] _ in self?.changeWithTick { $0.typeface = typeface } }, for: .primaryActionTriggered)
            typefaces[typeface] = button
            return button
        }), spacing: 8))
        addHeader(String(localized: "Edge", comment: "Subtitle look part: what sets the letters off from the picture"), top: 14)
        addArrangedSubview(scrollingRow(UIStackView(arrangedSubviews: SubtitleLook.Edge.allCases.map { edge in
            let button = Self.chip(title: edge.title)
            button.addAction(UIAction { [weak self] _ in self?.changeWithTick { $0.edge = edge } }, for: .primaryActionTriggered)
            edges[edge] = button
            return button
        }), spacing: 8))
    }

    private func buildBacking() {
        addHeader(String(localized: "Behind the Words", comment: "Subtitle look part"), top: 14)
        addArrangedSubview(scrollingRow(UIStackView(arrangedSubviews: SubtitleLook.Backing.allCases.map { backing in
            let button = Self.chip(title: backing.title)
            button.addAction(UIAction { [weak self] _ in self?.changeWithTick { look in
                look.backing = backing
                if backing == .none, look.edge == .none { look.edge = .shadow }
            } }, for: .primaryActionTriggered)
            backings[backing] = button
            return button
        }), spacing: 8))
        strength.minimumValue = Float(SubtitleLook.strengths.lowerBound)
        strength.maximumValue = Float(SubtitleLook.strengths.upperBound)
        strength.minimumValueImage = UIImage(systemName: "circle.dotted")
        strength.maximumValueImage = UIImage(systemName: "circle.fill")
        strength.accessibilityLabel = String(localized: "Opacity", comment: "Subtitle look part: how much of the picture the card behind the words hides")
        strength.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let value = (Double(self.strength.value) * 50).rounded() / 50
            self.change { $0.strength = value }
        }, for: .valueChanged)
        strengthRow = strength
        addArrangedSubview(strength)
    }

    private func buildMotion() {
        if let last = arrangedSubviews.last { setCustomSpacing(18, after: last) }
        addArrangedSubview(row(String(localized: "Word by Word", comment: "Subtitle look part: words light up as they are said"), followsWords) { look, on in
            look.followsWords = on
            look.said = on ? look.said ?? Self.lit : nil
        })
        addArrangedSubview(row(String(localized: "Glow"), glows) { look, on in look.glow = on ? Self.lit : nil })
    }

    private func buildColors() {
        addHeader(String(localized: "Colors"), top: 14)
        addWell(String(localized: "Words", comment: "Subtitle look color: the letters")) { $0.text } set: { $0.text = $1 }
        addWell(String(localized: "Said", comment: "Subtitle look color: the words already said")) { $0.followsWords ? $0.said ?? $0.text : nil } set: { $0.said = $1 }
        addWell(String(localized: "Behind", comment: "Subtitle look color: what stands behind the words")) { $0.backing == .none ? nil : $0.back } set: { $0.back = $1 }
        addWell(String(localized: "Edge", comment: "Subtitle look part: what sets the letters off from the picture")) { $0.edge == .none ? nil : $0.edgeInk } set: { $0.edgeInk = $1 }
        addWell(String(localized: "Glow")) { $0.glow } set: { $0.glow = $1 }
        let row = UIStackView(arrangedSubviews: wells.map(\.column))
        row.distribution = .fillEqually
        addArrangedSubview(row)
    }

    private func buildMark() {
        addHeader(String(localized: "Read Aloud in Chat", comment: "Subtitle look part: the mark after a chat message the streamer read aloud"), top: 18)
        addArrangedSubview(scrollingRow(UIStackView(arrangedSubviews: SubtitleLook.Mark.allCases.map { mark in
            let button = Self.chip(title: mark.text)
            button.accessibilityLabel = mark.title
            button.addAction(UIAction { [weak self] _ in self?.changeWithTick { $0.mark = mark } }, for: .primaryActionTriggered)
            marks[mark] = button
            return button
        }), spacing: 8))
        addArrangedSubview(sample)
    }

    private func buildReset() {
        resetButton.configuration?.title = String(localized: "Back to Standard")
        resetButton.configuration?.cornerStyle = .capsule
        resetButton.addAction(UIAction { [weak self] _ in self?.pick(.standard) }, for: .primaryActionTriggered)
        if let last = arrangedSubviews.last { setCustomSpacing(26, after: last) }
        addArrangedSubview(resetButton)
        footnote.font = .preferredFont(forTextStyle: .footnote)
        footnote.adjustsFontForContentSizeCategory = true
        footnote.textColor = Theme.secondaryText
        footnote.numberOfLines = 0
        setCustomSpacing(18, after: resetButton)
        addArrangedSubview(footnote)
    }

    private func changeWithTick(_ edit: (inout SubtitleLook) -> Void) {
        Haptics.selection()
        change(edit)
    }

    private static let lit = SubtitleLook.Ink(SupporterAccent.gold.color)

    private func addWell(_ title: String, ink: @escaping (SubtitleLook) -> SubtitleLook.Ink?, set: @escaping (inout SubtitleLook, SubtitleLook.Ink) -> Void) {
        let well = UIColorWell()
        well.supportsAlpha = false
        well.title = title
        well.accessibilityLabel = title
        well.addAction(UIAction { [weak self, weak well] _ in
            guard let color = well?.selectedColor else { return }
            self?.change { set(&$0, SubtitleLook.Ink(color)) }
        }, for: .valueChanged)
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        label.textColor = Theme.secondaryText
        let column = UIStackView(arrangedSubviews: [well, label])
        column.axis = .vertical
        column.alignment = .center
        column.spacing = 4
        wells.append((well, column, ink))
    }

    private func row(_ title: String, _ toggle: UISwitch, set: @escaping (inout SubtitleLook, Bool) -> Void) -> UIView {
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        toggle.accessibilityLabel = title
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let toggle else { return }
            self?.changeWithTick { set(&$0, toggle.isOn) }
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

    private func scrollingRow(_ row: UIStackView, spacing: CGFloat, outset: CGFloat = 0) -> UIView {
        row.spacing = spacing
        row.alignment = .top
        row.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.clipsToBounds = false
        scroll.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: -outset),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        return scroll
    }

    /// A choice as wide as its name: a stack makes all of them as wide as the longest when a name may take a second line.
    private static func chip(title: String, font: SupporterChatFont? = nil) -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.title = title
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.cornerStyle = .capsule
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var updated = attributes
            let size = UIFont.preferredFont(forTextStyle: .subheadline).pointSize
            updated.font = (font ?? .standard).font(ofSize: size, weight: .semibold)
            return updated
        }
        return UIButton(configuration: configuration)
    }

    /// A preset's own name written in it over the picture looks are tried on.
    private static func picture(of look: SubtitleLook) -> UIImage {
        let bounds = CGRect(origin: .zero, size: cardSize)
        return UIGraphicsImageRenderer(size: cardSize).image { context in
            UIBezierPath(roundedRect: bounds, cornerRadius: 12).addClip()
            SubtitleScene.draw(in: bounds, of: context.cgContext)
            var style = SubtitleStyle.dressed(in: look)
            style.size = 1
            let font = style.font(of: 14)
            let typesetter = SubtitleTypesetter(width: cardSize.width - 22, rows: 2) { ($0 as NSString).size(withAttributes: [.font: font]).width }
            let rows = typesetter.pages(of: look.title, from: 0, to: 1).first?.rows ?? [look.title]
            let painter = SubtitlePainter(blocks: [SubtitleStage.Block(line: 0, rows: rows, said: 0.5)], style: style, points: 14)
            let size = painter.size
            painter.draw(in: CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
        }.withRenderingMode(.alwaysOriginal)
    }

    private static func select(card: UIButton, _ selected: Bool, tint: UIColor) {
        card.configuration?.background.strokeColor = selected ? tint : .clear
        card.configuration?.background.strokeWidth = selected ? 2.5 : 0
        card.accessibilityTraits = selected ? [.button, .selected] : .button
    }

    private static func select(chip button: UIButton, _ selected: Bool, tint: UIColor) {
        button.configuration?.baseBackgroundColor = selected ? tint : nil
        button.configuration?.baseForegroundColor = selected ? ChatStyleControls.onColor(tint) : nil
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }
}
