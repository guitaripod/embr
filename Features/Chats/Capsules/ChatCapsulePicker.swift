import EmbrCore
import UIKit

/// The effects a chat's capsule can have, each on a capsule of its own with its name on it and all of them playing, so
/// the choice shows what it is a choice of. Three stand in a line, two where the names need the room.
final class ChatCapsulePicker: UIView {
    var onPick: ((ChatCapsule.Effect) -> Void)?

    private let stage = ChatCapsuleStageView()
    private let options: [Option] = ChatCapsule.Effect.allCases.map { Option(effect: $0) }
    private var style = ChatStyle.plain
    private var laidOutWidth: CGFloat = 0
    private static let spacing = CGSize(width: 12, height: 14)
    /// How much smaller a name may get before a line holds fewer.
    private static let acceptable: CGFloat = 0.85

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(stage)
        stage.onReady = { [weak self] in self?.render() }
        for option in options {
            option.addAction(UIAction { [weak self, weak option] _ in
                guard let self, let option else { return }
                self.onPick?(option.effect)
                self.stage.note(messages: 3, in: option.effect.rawValue)
            }, for: .touchUpInside)
            option.onPress = { [weak self] in self?.render() }
            addSubview(option)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (picker: ChatCapsulePicker, _) in
            picker.laidOutWidth = 0
            picker.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ next: ChatStyle) {
        guard next != style else { return }
        style = next
        render()
    }

    private var lineHeight: CGFloat {
        max(38, UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 38, compatibleWith: traitCollection).rounded())
    }

    private func columns(in width: CGFloat) -> Int {
        let word = options.map(\.nameWidth).max() ?? 0
        let room = (width - Self.spacing.width * 2) / 3 - Option.inset * 2
        return room >= word * Self.acceptable ? 3 : 2
    }

    override var intrinsicContentSize: CGSize {
        let width = bounds.width > 0 ? bounds.width : 320
        let lines = CGFloat((options.count + columns(in: width) - 1) / columns(in: width))
        return CGSize(width: UIView.noIntrinsicMetric, height: lines * lineHeight + (lines - 1) * Self.spacing.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != laidOutWidth, bounds.width > 0 else { return }
        laidOutWidth = bounds.width
        let count = columns(in: bounds.width)
        let width = ((bounds.width - Self.spacing.width * CGFloat(count - 1)) / CGFloat(count)).rounded(.down)
        for (index, option) in options.enumerated() {
            let origin = CGPoint(
                x: CGFloat(index % count) * (width + Self.spacing.width),
                y: CGFloat(index / count) * (lineHeight + Self.spacing.height)
            )
            option.frame = CGRect(origin: origin, size: CGSize(width: width, height: lineHeight))
        }
        invalidateIntrinsicContentSize()
        render()
    }

    private func render() {
        guard laidOutWidth > 0 else { return }
        let page = ChatStyle.Ink(Theme.background, traits: traitCollection)
        let text = ChatStyle.Ink(Theme.primaryText, traits: traitCollection)
        let paint = style.capsulePaint(page: page, text: text, fallback: ChatStyle.Ink(Theme.accent, traits: traitCollection))
        let figures = options.map { option in
            ChatCapsuleFigure(
                id: option.effect.rawValue, frame: option.frame,
                capsule: ChatCapsule(option.effect, strength: style.capsule.strength, colors: style.capsule.colors),
                paint: paint, isSelected: option.effect == style.capsule.effect, isPressed: option.isHighlighted,
                isDark: traitCollection.userInterfaceStyle == .dark, fill: ChatCapsule.fill(unread: 12)
            )
        }
        for option in options {
            option.show(paint, selected: option.effect == style.capsule.effect, drawnByStage: stage.isPlaying && option.effect != .none)
        }
        stage.show(figures.filter { $0.capsule.effect != .none }, row: bounds.size)
    }

    /// One effect's capsule: its name, and the capsule itself where nothing plays on it.
    private final class Option: UIControl {
        static let inset: CGFloat = 12
        let effect: ChatCapsule.Effect
        var onPress: (() -> Void)?
        private let label = UILabel()
        private let body = UIView()

        init(effect: ChatCapsule.Effect) {
            self.effect = effect
            super.init(frame: .zero)
            body.isUserInteractionEnabled = false
            addSubview(body)
            label.text = effect.title
            label.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
            label.adjustsFontForContentSizeCategory = true
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.6
            label.textAlignment = .center
            addSubview(label)
            isAccessibilityElement = true
            accessibilityLabel = effect.title
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        var nameWidth: CGFloat { label.intrinsicContentSize.width }

        override func layoutSubviews() {
            super.layoutSubviews()
            body.frame = bounds
            body.layer.cornerRadius = bounds.height / 2
            label.frame = bounds.insetBy(dx: Self.inset, dy: 0)
        }

        override var isHighlighted: Bool {
            didSet {
                guard isHighlighted != oldValue else { return }
                onPress?()
            }
        }

        func show(_ paint: ChatStyle.CapsulePaint, selected: Bool, drawnByStage: Bool) {
            body.isHidden = drawnByStage
            body.backgroundColor = selected ? paint.selectedFill.uiColor : .tertiarySystemFill
            label.textColor = (selected ? paint.selectedText : paint.text).uiColor
            accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }
}
