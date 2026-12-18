import Combine
import UIKit

/// The small capsule at the foot of a chat while a Founding Member look is worn in it: the look's flame and "Keep this look",
/// which opens the fitting room. It shows only while the look is on, which only the viewer asked for.
@MainActor
final class LookTastePill: UIControl {
    var onKeep: (() -> Void)?
    /// Told when the pill comes or goes, so the chat can keep its newest line clear of it.
    var onShownChange: ((Bool) -> Void)?
    /// Hidden while the new-messages pill holds the same spot.
    var givesWay = false {
        didSet { if givesWay != oldValue { render() } }
    }

    private let flame = UIImageView()
    private let label = UILabel()
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private var cancellables = Set<AnyCancellable>()

    init() {
        super.init(frame: .zero)
        setUp()
        LookTasteStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        render()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setUp() {
        blur.isUserInteractionEnabled = false
        blur.clipsToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blur)

        flame.image = UIImage(systemName: "flame.fill")
        flame.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        flame.setContentHuggingPriority(.required, for: .horizontal)
        label.text = String(localized: "Keep this look")
        label.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        label.adjustsFontForContentSizeCategory = true
        label.maximumContentSizeCategory = .extraExtraLarge
        label.textColor = Theme.primaryText

        let row = UIStackView(arrangedSubviews: [flame, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "Keep this look")
        accessibilityHint = String(localized: "You're trying a Founding Member look in your chat. Only you see it, until you leave this stream.")
        addAction(UIAction { [weak self] _ in self?.onKeep?() }, for: .primaryActionTriggered)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        blur.layer.cornerRadius = bounds.height / 2
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }

    private func render() {
        let worn = LookTasteStore.shared.worn
        if let worn { flame.tintColor = worn.badgeColor.color }
        let shown = worn != nil
        let visible = shown && !givesWay
        if isHidden == visible { isHidden = !visible }
        if shown != reservesRoom {
            reservesRoom = shown
            onShownChange?(shown)
        }
    }

    /// Whether the chat keeps room at its foot for the pill: for as long as a look is worn, so the newest line does
    /// not jump when the pill gives way to the new-messages pill.
    private(set) var reservesRoom = false
}
