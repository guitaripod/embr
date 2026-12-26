import UIKit

/// A setting's values side by side, each as a small drawn device showing how it ends, as iOS offers Light and Dark: the
/// picture, its name and a mark under the chosen one.
@MainActor
final class FloatingChoicesView: UIView {
    struct Choice {
        let title: String
        let scene: FloatingStageView.Scene
        let isChosen: Bool
        let choose: () -> Void
    }

    private let row = UIStackView()
    private var cards: [FloatingChoiceCard] = []

    init(_ choices: [Choice]) {
        super.init(frame: .zero)
        row.distribution = .fillEqually
        row.alignment = .fill
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let trailing = row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        trailing.priority = .defaultHigh
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            trailing,
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])
        cards = choices.map { _ in FloatingChoiceCard() }
        cards.forEach(row.addArrangedSubview)
        show(choices)
        backgroundColor = Theme.groupedRow
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ choices: [Choice]) {
        for (card, choice) in zip(cards, choices) { card.show(choice) }
    }
}

@MainActor
private final class FloatingChoiceCard: UIControl {
    private static let ring: CGFloat = 3
    private static let height: CGFloat = 116

    private let stage = FloatingStageView()
    private let ringView = UIView()
    private let label = UILabel()
    private let mark = UIImageView()
    private var choose: (() -> Void)?

    init() {
        super.init(frame: .zero)
        ringView.layer.borderWidth = 2
        ringView.layer.cornerCurve = .continuous
        ringView.isUserInteractionEnabled = false
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.numberOfLines = 0
        label.textColor = Theme.primaryText
        mark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title3)
        mark.contentMode = .center
        for view in [ringView, stage, label, mark] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let height = stage.heightAnchor.constraint(equalToConstant: Self.height)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: topAnchor, constant: Self.ring + 2),
            stage.centerXAnchor.constraint(equalTo: centerXAnchor),
            height,
            stage.widthAnchor.constraint(equalTo: stage.heightAnchor, multiplier: stage.aspect),
            stage.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -2 * (Self.ring + 2)),
            ringView.topAnchor.constraint(equalTo: stage.topAnchor, constant: -Self.ring - 1),
            ringView.bottomAnchor.constraint(equalTo: stage.bottomAnchor, constant: Self.ring + 1),
            ringView.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: -Self.ring - 1),
            ringView.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: Self.ring + 1),
            label.topAnchor.constraint(equalTo: stage.bottomAnchor, constant: 10),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            mark.topAnchor.constraint(greaterThanOrEqualTo: label.bottomAnchor, constant: 6),
            mark.centerXAnchor.constraint(equalTo: centerXAnchor),
            mark.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        isAccessibilityElement = true
        addAction(UIAction { [weak self] _ in
            guard let self, !isSelected else { return }
            Haptics.selection()
            choose?()
        }, for: .touchUpInside)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in view.drawRing() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ choice: FloatingChoicesView.Choice) {
        choose = choice.choose
        stage.scene = choice.scene
        label.text = choice.title
        isSelected = choice.isChosen
        mark.image = UIImage(systemName: choice.isChosen ? "checkmark.circle.fill" : "circle")
        mark.tintColor = choice.isChosen ? Theme.accent : .tertiaryLabel
        accessibilityLabel = choice.title
        accessibilityTraits = choice.isChosen ? [.button, .selected] : .button
        drawRing()
    }

    override var isHighlighted: Bool {
        didSet { stage.alpha = isHighlighted ? 0.7 : 1 }
    }

    private func drawRing() {
        ringView.layer.borderColor = (isSelected ? Theme.accent : .clear).resolvedColor(with: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let unit = stage.bounds.width / (stage.isPad ? 380 : 190)
        ringView.layer.cornerRadius = (stage.isPad ? 14 : 22) * unit + Self.ring + 1
    }
}
