import UIKit

/// The last row of the list of what was said: why no more lines come for now, and what a tap does about it.
final class SaidStateCell: UICollectionViewCell {
    private let button = UIButton(configuration: .plain())
    private var act: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18)
        button.configuration?.imagePadding = 10
        button.configuration?.titleAlignment = .leading
        button.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .subheadline)
        button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .subheadline)
            return attributes
        }
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = "said.state"
        button.addAction(UIAction { [weak self] _ in self?.act?() }, for: .primaryActionTriggered)
        button.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Says `notice`. A tap opens `menu` where there is one and calls `act` otherwise.
    func configure(_ notice: PlayerPill.Content, menu: UIMenu?, act: @escaping () -> Void) {
        self.act = act
        button.configuration?.title = notice.text
        button.configuration?.subtitle = notice.progress.map { $0.formatted(.percent.precision(.fractionLength(0))) }
        button.configuration?.image = UIImage(systemName: notice.symbol)
        button.configuration?.baseForegroundColor = notice.isAction ? Theme.accent : Theme.secondaryText
        button.configuration?.indicator = menu == nil ? .none : .popup
        button.menu = menu
        button.showsMenuAsPrimaryAction = menu != nil
        button.isUserInteractionEnabled = notice.isAction
        button.accessibilityTraits = notice.isAction ? .button : .staticText
    }
}
