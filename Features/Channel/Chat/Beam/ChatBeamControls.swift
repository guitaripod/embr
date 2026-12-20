import UIKit
import EmbrCore

/// Every part of the chat beam as controls: whether it shows, the presets, its form, its colors and how it moves. It
/// shows a beam and reports each change; the sheet decides what the change does. Built a little each frame, within a
/// few milliseconds, as the chat style's controls are, so the sheet keeps moving while it fills.
final class ChatBeamControls: UIStackView {
    var onChange: ((ChatBeam) -> Void)?
    var onEnabledChange: ((Bool) -> Void)?

    private static let frameBudget: Duration = .milliseconds(5)
    private static let swatchSize = CGSize(width: 92, height: 58)
    private static let cardInset: CGFloat = 4

    private var unbuilt: [() -> Void] = []
    private var buildSteps: CADisplayLink?
    private var beam = ChatBeam.standard
    private var enabled = true
    private let enabledSwitch = UISwitch()
    private var presetButtons: [String: UIButton] = [:]
    private var formButtons: [ChatBeam.Form: UIButton] = [:]
    private let followsAccent = UISwitch()
    private let wells = (0..<ChatBeam.maximumColors).map { _ in UIColorWell() }
    private var wellsRow = UIStackView()
    private let brightness = UISlider()
    private let speed = UISlider()
    private let height = UISlider()
    private let reacts = UISwitch()
    private let resetButton = UIButton(configuration: .gray())
    private var designed: [UIView] = []
    private var sketched: Set<String> = []
    private var revealedPreset = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .vertical
        spacing = 10
        let presets = ChatBeam.shelves.flatMap { shelf, beams in
            [{ [unowned self] in self.addShelf(shelf) }] + beams.map { template in { [unowned self] in self.addPreset(template, on: shelf) } }
        }
        enqueue([buildSwitch, buildPresetHeader] + presets + [buildForms, buildColors, buildMotion, buildReset])
        Task { [weak self] in
            _ = await ChatBeamRenderer.parts()
            self?.redrawSketchedSwatches()
        }
    }

    private func enqueue(_ steps: [() -> Void]) {
        unbuilt += steps
        guard buildSteps == nil, !unbuilt.isEmpty else { return }
        let link = CADisplayLink(target: self, selector: #selector(buildOnFrame))
        link.add(to: .main, forMode: .common)
        buildSteps = link
    }

    /// Draws again, with the shader, the cards that were sketched because the pipeline was not built yet when they
    /// were made, a card a step.
    private func redrawSketchedSwatches() {
        let ids = sketched
        sketched = []
        enqueue(ids.compactMap { id in
            guard let template = ChatBeam.template(id: id) else { return nil }
            return { [unowned self] in
                let swatch = Self.swatch(for: template)
                if !swatch.rendered { sketched.insert(id) }
                presetButtons[id]?.configuration?.image = swatch.image
            }
        })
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
        show(beam, enabled: enabled)
        guard unbuilt.isEmpty, let steps = buildSteps else { return }
        steps.invalidate()
        buildSteps = nil
        if !revealedPreset {
            revealedPreset = true
            revealChosenPreset()
        }
    }

    /// Scrolls the chosen preset's shelf so its card is in view, for a beam whose preset sits past the screen's edge.
    private func revealChosenPreset() {
        guard let id = beam.template, let button = presetButtons[id], let scroll = button.superview?.superview as? UIScrollView else { return }
        layoutIfNeeded()
        scroll.scrollRectToVisible(button.frame.insetBy(dx: -16, dy: 0), animated: false)
    }

    func show(_ beam: ChatBeam, enabled: Bool) {
        self.beam = beam
        self.enabled = enabled
        let tint = tintColor ?? Theme.accent
        enabledSwitch.isOn = enabled
        enabledSwitch.onTintColor = tint
        for (id, button) in presetButtons { Self.select(preset: button, id == beam.template, tint: tint) }
        for (form, button) in formButtons { Self.select(chip: button, form == beam.form, tint: tint) }
        followsAccent.isOn = beam.followsAccent
        followsAccent.onTintColor = tint
        wellsRow.isHidden = beam.followsAccent
        let colors = beam.colors.isEmpty ? [] : beam.shaderColors(accent: .white)
        for (index, well) in wells.enumerated() where index < colors.count {
            if well.selectedColor.map({ ChatStyle.Ink($0) }) != colors[index] { well.selectedColor = colors[index].uiColor }
        }
        brightness.value = Float(beam.brightness)
        speed.value = Float(beam.speed)
        height.value = Float(beam.height)
        for slider in [brightness, speed, height] { slider.minimumTrackTintColor = tint }
        reacts.isOn = beam.reacts
        reacts.onTintColor = tint
        resetButton.isEnabled = !beam.isStandard
        for view in designed { view.alpha = enabled ? 1 : 0.45 }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        show(beam, enabled: enabled)
    }

    private func change(_ edit: (inout ChatBeam) -> Void) {
        let next = beam.changed(edit)
        guard next != beam else { return }
        show(next, enabled: enabled)
        onChange?(next)
    }

    private func pick(_ next: ChatBeam) {
        guard next != beam else { return }
        Haptics.selection()
        show(next, enabled: enabled)
        onChange?(next)
    }

    private func buildSwitch() {
        enabledSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            self.onEnabledChange?(self.enabledSwitch.isOn)
        }, for: .valueChanged)
        addArrangedSubview(row(String(localized: "Chat Beam"), enabledSwitch))
        addFootnote(String(localized: "A beam of light along the bottom of a stream's chat that flares and sends up a spark with each message. Turning it off is free."))
    }

    private func buildPresetHeader() {
        addHeader(String(localized: "Presets"), top: 22, large: true)
    }

    private var presetShelves: [ChatBeam.Shelf: UIStackView] = [:]

    private func addShelf(_ shelf: ChatBeam.Shelf) {
        addHeader(shelf.title, top: shelf == ChatBeam.Shelf.allCases.first ? 6 : 14)
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 12
        presetShelves[shelf] = row
        let scroller = scrollingRow(row)
        designed.append(scroller)
        addArrangedSubview(scroller)
    }

    private func addPreset(_ template: ChatBeam, on shelf: ChatBeam.Shelf) {
        guard let id = template.template else { return }
        var configuration = UIButton.Configuration.plain()
        let swatch = Self.swatch(for: template)
        if !swatch.rendered { sketched.insert(id) }
        configuration.image = swatch.image
        configuration.title = ChatBeam.title(ofTemplate: id)
        configuration.imagePlacement = .top
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(top: Self.cardInset, leading: Self.cardInset, bottom: Self.cardInset, trailing: Self.cardInset)
        configuration.background.cornerRadius = 16
        configuration.titleAlignment = .center
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var updated = attributes
            updated.font = .preferredFont(forTextStyle: .caption1).withWeight(.semibold)
            return updated
        }
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { [weak self] _ in self?.pick(template) }, for: .primaryActionTriggered)
        Self.holdCardWidth(button)
        presetButtons[id] = button
        presetShelves[shelf]?.addArrangedSubview(button)
    }

    /// Keeps a preset card as wide as its picture, its title wrapping beneath: a shelf scrolls sideways, so nothing
    /// sets its width, and a long title let Auto Layout squeeze every card on the shelf until the pictures overlapped.
    private static func holdCardWidth(_ button: UIButton) {
        button.widthAnchor.constraint(equalToConstant: swatchSize.width + cardInset * 2).isActive = true
    }

    private func buildForms() {
        addHeader(String(localized: "Make It Yours"), top: 30, large: true)
        addHeader(String(localized: "Form"), top: 4)
        let buttons = ChatBeam.Form.allCases.map { form -> UIButton in
            let button = Self.chip(title: form.title, symbol: form.symbol)
            button.addAction(UIAction { [weak self] _ in
                Haptics.selection()
                self?.change { $0.form = form }
            }, for: .primaryActionTriggered)
            formButtons[form] = button
            return button
        }
        let perLine = 4
        let grid = UIStackView(arrangedSubviews: stride(from: 0, to: buttons.count, by: perLine).map { start in
            let line = UIStackView(arrangedSubviews: Array(buttons[start..<min(start + perLine, buttons.count)]))
            line.axis = .horizontal
            line.spacing = 8
            line.distribution = .fillEqually
            return line
        })
        grid.axis = .vertical
        grid.spacing = 8
        designed.append(grid)
        addArrangedSubview(grid)
    }

    private func buildColors() {
        addHeader(String(localized: "Colors"), top: 18)
        followsAccent.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            let follow = self.followsAccent.isOn
            let current = self.beam.shaderColors(accent: ChatStyle.Ink(Theme.accent))
            self.change { $0.colors = follow ? [] : current }
        }, for: .valueChanged)
        let accentRow = row(String(localized: "Follow App Accent"), followsAccent)
        for (index, well) in wells.enumerated() {
            well.supportsAlpha = false
            well.title = String(localized: "Beam Color \(index + 1)")
            well.accessibilityLabel = well.title
            well.addAction(UIAction { [weak self, weak well] _ in
                guard let self, let color = well?.selectedColor else { return }
                var colors = self.beam.shaderColors(accent: ChatStyle.Ink(Theme.accent))
                colors[index] = ChatStyle.Ink(color)
                self.change { $0.colors = colors }
            }, for: .valueChanged)
        }
        let labels = [String(localized: "Light"), String(localized: "Body"), String(localized: "Depth")]
        wellsRow = UIStackView(arrangedSubviews: zip(wells, labels).map { well, title in
            let label = UILabel()
            label.text = title
            label.font = .preferredFont(forTextStyle: .caption1)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = Theme.secondaryText
            let column = UIStackView(arrangedSubviews: [well, label])
            column.axis = .vertical
            column.alignment = .center
            column.spacing = 4
            return column
        })
        wellsRow.axis = .horizontal
        wellsRow.distribution = .fillEqually
        let colors = UIStackView(arrangedSubviews: [accentRow, wellsRow])
        colors.axis = .vertical
        colors.spacing = 12
        designed.append(colors)
        addArrangedSubview(colors)
    }

    private func buildMotion() {
        addHeader(String(localized: "Motion"), top: 18)
        let sliders = [
            slider(brightness, String(localized: "Brightness"), ChatBeam.brightnessRange, symbols: ("sun.min", "sun.max.fill")) { $0.brightness = $1 },
            slider(speed, String(localized: "Speed"), ChatBeam.speedRange, symbols: ("tortoise", "hare.fill")) { $0.speed = $1 },
            slider(height, String(localized: "Height"), ChatBeam.heightRange, symbols: ("arrow.down.to.line", "arrow.up.to.line")) { $0.height = $1 },
        ]
        reacts.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            self.change { $0.reacts = self.reacts.isOn }
        }, for: .valueChanged)
        let motion = UIStackView(arrangedSubviews: sliders + [row(String(localized: "Flare with Chat"), reacts)])
        motion.axis = .vertical
        motion.spacing = 14
        designed.append(motion)
        addArrangedSubview(motion)
    }

    private func buildReset() {
        resetButton.configuration?.title = String(localized: "Back to Standard")
        resetButton.configuration?.cornerStyle = .capsule
        resetButton.addAction(UIAction { [weak self] _ in self?.pick(.standard) }, for: .primaryActionTriggered)
        if let last = arrangedSubviews.last { setCustomSpacing(26, after: last) }
        designed.append(resetButton)
        addArrangedSubview(resetButton)
    }

    private func slider(
        _ slider: UISlider,
        _ title: String,
        _ range: ClosedRange<Double>,
        symbols: (String, String),
        set: @escaping (inout ChatBeam, Double) -> Void
    ) -> UIView {
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        slider.minimumValueImage = UIImage(systemName: symbols.0)
        slider.maximumValueImage = UIImage(systemName: symbols.1)
        slider.accessibilityLabel = title
        slider.addAction(UIAction { [weak self, weak slider] _ in
            guard let slider else { return }
            self?.change { set(&$0, Double(slider.value)) }
        }, for: .valueChanged)
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        label.adjustsFontForContentSizeCategory = true
        let column = UIStackView(arrangedSubviews: [label, slider])
        column.axis = .vertical
        column.spacing = 4
        return column
    }

    private func row(_ title: String, _ toggle: UISwitch) -> UIView {
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        toggle.accessibilityLabel = title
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
        designed.append(header)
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

    private func scrollingRow(_ row: UIStackView) -> UIView {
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

    private static func chip(title: String, symbol: String) -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.title = title
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePlacement = .top
        configuration.imagePadding = 4
        configuration.cornerStyle = .large
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 4, bottom: 10, trailing: 4)
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var updated = attributes
            updated.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
            return updated
        }
        return UIButton(configuration: configuration)
    }

    /// A preset as a small dark card with its beam along the bottom, drawn by the beam's own shader, or sketched until
    /// the shader is ready.
    private static func swatch(for beam: ChatBeam) -> (image: UIImage, rendered: Bool) {
        let size = swatchSize
        let inks = beam.shaderColors(accent: ChatStyle.Ink(SupporterAccent.violet.color))
        let scale = max(UITraitCollection.current.displayScale, 2)
        let picture = ChatBeamRenderer.picture(
            of: beam,
            colors: inks.map { SIMD3<Float>(Float($0.red), Float($0.green), Float($0.blue)) },
            size: size,
            scale: scale
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let card = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 12)
            card.addClip()
            UIColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            if let picture {
                UIImage(cgImage: picture, scale: scale, orientation: .up).draw(in: CGRect(origin: .zero, size: size))
            } else {
                sketch(beam, colors: inks.map(\.uiColor), size: size, in: context.cgContext)
            }
            UIImage(systemName: beam.form.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))?
                .withTintColor(inks[0].uiColor, renderingMode: .alwaysOriginal)
                .draw(at: CGPoint(x: 8, y: 7))
        }.withRenderingMode(.alwaysOriginal)
        return (image, picture != nil)
    }

    /// The beam as glows and a line, for a card drawn before the shader is ready.
    private static func sketch(_ beam: ChatBeam, colors: [UIColor], size: CGSize, in cg: CGContext) {
        let space = CGColorSpaceCreateDeviceRGB()
        let glow = CGGradient(colorsSpace: space, colors: [colors[1].withAlphaComponent(0.85).cgColor, colors[2].withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        for (index, x) in [0.2, 0.5, 0.8].enumerated() {
            let center = CGPoint(x: size.width * x, y: size.height + 4)
            let radius = size.height * (index == 1 ? 0.95 : 0.7) * beam.height
            cg.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
        let line = CGGradient(colorsSpace: space, colors: [colors[2].cgColor, colors[0].cgColor, colors[1].cgColor, colors[2].cgColor] as CFArray, locations: [0, 0.35, 0.7, 1])!
        cg.saveGState()
        cg.clip(to: CGRect(x: 0, y: size.height - 4, width: size.width, height: 2.5))
        cg.drawLinearGradient(line, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
        cg.restoreGState()
    }

    private static func select(preset button: UIButton, _ selected: Bool, tint: UIColor) {
        button.configuration?.background.strokeColor = selected ? tint : .clear
        button.configuration?.background.strokeWidth = selected ? 2.5 : 0
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }

    private static func select(chip button: UIButton, _ selected: Bool, tint: UIColor) {
        button.configuration?.baseBackgroundColor = selected ? tint : nil
        button.configuration?.baseForegroundColor = selected ? ChatStyleControls.onColor(tint) : nil
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }
}
