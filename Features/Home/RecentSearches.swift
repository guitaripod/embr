import UIKit

/// The last few searches that led somewhere (a result was opened), newest first, kept on this device so an empty
/// search screen starts with them.
@MainActor
struct RecentSearches {
    private static let key = "search.recent"
    static let limit = 8

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var all: [String] {
        defaults.stringArray(forKey: Self.key) ?? []
    }

    func record(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = all.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        list.insert(trimmed, at: 0)
        defaults.set(Array(list.prefix(Self.limit)), forKey: Self.key)
    }

    func remove(_ query: String) {
        defaults.set(all.filter { $0 != query }, forKey: Self.key)
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}

/// One recent search as a capsule on the empty search screen's rail.
@MainActor
final class RecentSearchChipCell: UICollectionViewCell {
    private let label = UILabel()
    private let icon = UIImageView(image: UIImage(systemName: "clock.arrow.circlepath"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = Theme.surface
        contentView.layer.cornerRadius = 17
        contentView.layer.cornerCurve = .continuous
        icon.tintColor = Theme.secondaryText
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.maximumContentSizeCategory = .accessibilityMedium
        label.textColor = Theme.primaryText
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -7),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        hoverStyle = UIHoverStyle(effect: .highlight, shape: .capsule)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.backgroundColor = isHighlighted ? Theme.surfaceElevated : Theme.surface }
    }

    func configure(with query: String) {
        label.text = query
        accessibilityLabel = String(localized: "Recent search, \(query)")
    }
}
