import UIKit
import EmbrCore

/// How the viewer has put the results in order, as the row of chips above them shows it.
struct SearchRefineState: Hashable {
    let sort: SearchSort
    let language: String?
    let languages: [String]
    let counts: [Int]
}

/// The row above search results: a chip for the order and, when the results come in more than one language, a chip
/// for the language. Each opens its menu on a tap. A chip that is set to something other than the default fills with
/// the accent, so a filtered list never passes for everything there is.
@MainActor
final class SearchRefineBarCell: UICollectionViewCell {
    private let sortButton = UIButton(type: .system)
    private let languageButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        let row = UIStackView(arrangedSubviews: [sortButton, languageButton, UIView()])
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        for button in [sortButton, languageButton] {
            button.showsMenuAsPrimaryAction = true
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.pointerStyleProvider = { button, effect, _ in
                UIPointerStyle(effect: effect, shape: .roundedRect(button.frame, radius: button.bounds.height / 2))
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(sortTitle: String, sortSymbol: String, sortIsSet: Bool, sortMenu: UIMenu, languageTitle: String?, languageIsSet: Bool, languageMenu: UIMenu?) {
        apply(to: sortButton, title: sortTitle, symbol: sortSymbol, isSet: sortIsSet)
        sortButton.menu = sortMenu
        sortButton.accessibilityLabel = String(localized: "Sort By")
        sortButton.accessibilityValue = sortTitle
        languageButton.isHidden = languageMenu == nil
        if let languageTitle, let languageMenu {
            apply(to: languageButton, title: languageTitle, symbol: "globe", isSet: languageIsSet)
            languageButton.menu = languageMenu
            languageButton.accessibilityLabel = String(localized: "Language")
            languageButton.accessibilityValue = languageTitle
        }
    }

    private func apply(to button: UIButton, title: String, symbol: String, isSet: Bool) {
        var config = isSet ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        config.cornerStyle = .capsule
        config.buttonSize = .small
        config.baseBackgroundColor = isSet ? Theme.accent : Theme.surface
        config.baseForegroundColor = isSet ? .white : Theme.primaryText
        config.image = UIImage(systemName: symbol)
        config.imagePadding = 5
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)
        var attributes = AttributeContainer()
        attributes.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .semibold))
        config.attributedTitle = AttributedString(title, attributes: attributes)
        config.indicator = .popup
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 10)
        button.configuration = config
    }
}
