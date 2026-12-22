import UIKit

/// One line of what was said with its time beside it, or above it at the largest text sizes. The time has the accent
/// while the picture can be taken back there.
@MainActor
final class SaidLineCell: UICollectionViewCell {
    struct Content: Equatable {
        var time: String
        var spokenTime: String
        var text: String
        /// The words as they were spoken, under their translation.
        var original: String?
        /// The widest time in the list, so every line begins at the same place.
        var timeWidth: CGFloat
        var isRightToLeft = false
    }

    /// Where the line is from the picture.
    enum Stand: Equatable {
        case said, now, ahead
    }

    private let timeLabel = UILabel()
    private let textLabel = UILabel()
    private let originalLabel = UILabel()
    private lazy var words = UIStackView(arrangedSubviews: [textLabel, originalLabel])
    private lazy var timeWidth = timeLabel.widthAnchor.constraint(equalToConstant: 0)
    /// Time and words beside each other, and the words under the time.
    private lazy var beside = [
        timeWidth,
        timeLabel.firstBaselineAnchor.constraint(equalTo: textLabel.firstBaselineAnchor),
        words.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 12),
        words.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.margin),
    ]
    private lazy var below = [
        timeLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.margin),
        words.leadingAnchor.constraint(equalTo: timeLabel.leadingAnchor),
        words.topAnchor.constraint(equalTo: timeLabel.bottomAnchor, constant: 2),
    ]
    private var stand = Stand.said
    private var isReachable = false

    private static let margin: CGFloat = 8

    static var timeFont: UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .medium))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        timeLabel.font = Self.timeFont
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        textLabel.font = .preferredFont(forTextStyle: .body)
        originalLabel.font = .preferredFont(forTextStyle: .footnote)
        originalLabel.textColor = Theme.secondaryText
        for label in [timeLabel, textLabel, originalLabel] { label.adjustsFontForContentSizeCategory = true }
        for label in [textLabel, originalLabel] { label.numberOfLines = 0 }
        words.axis = .vertical
        words.spacing = 2
        for part in [timeLabel, words] {
            part.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(part)
        }
        let foot = words.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.margin)
        foot.priority = .init(999)
        NSLayoutConstraint.activate([
            timeLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            words.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            foot,
        ])
        isAccessibilityElement = true
        stackForTextSize()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: Self, _) in cell.stackForTextSize() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ content: Content, stand: Stand, isReachable: Bool) {
        timeLabel.text = content.time
        timeWidth.constant = content.timeWidth
        textLabel.text = content.text
        originalLabel.text = content.original
        originalLabel.isHidden = content.original == nil
        textLabel.textAlignment = content.isRightToLeft ? .right : .natural
        accessibilityLabel = [content.text, content.original].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = content.spokenTime
        self.stand = stand
        self.isReachable = isReachable
        showStand()
        setNeedsUpdateConfiguration()
    }

    /// Follows the picture past the line, and the line out of reach.
    func update(stand: Stand, isReachable: Bool) {
        guard stand != self.stand || isReachable != self.isReachable else { return }
        self.stand = stand
        self.isReachable = isReachable
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.showStand()
            self.setNeedsUpdateConfiguration()
            self.layoutIfNeeded()
        }
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        var background = UIBackgroundConfiguration.clear()
        background.cornerRadius = 12
        background.backgroundInsets = NSDirectionalEdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8)
        background.backgroundColor = state.isHighlighted && isReachable ? Theme.surfaceElevated : stand == .now ? Theme.highlightedMessage : .clear
        backgroundConfiguration = background
    }

    private func showStand() {
        timeLabel.textColor = isReachable ? Theme.accent : .tertiaryLabel
        textLabel.textColor = stand == .ahead ? Theme.secondaryText : Theme.primaryText
        accessibilityTraits = isReachable ? .button : .staticText
        if stand == .now { accessibilityTraits.insert(.selected) }
    }

    private func stackForTextSize() {
        let isLarge = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        NSLayoutConstraint.deactivate(isLarge ? beside : below)
        NSLayoutConstraint.activate(isLarge ? below : beside)
        timeLabel.textAlignment = isLarge ? .natural : .right
    }
}
