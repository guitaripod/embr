import UIKit

/// A list row without accessories whose content stands between the row's own margins. The view inside a row takes its
/// margins from the row, but UIKit drops the trailing one of a row it moves a few points while the list settles (iOS 27.3),
/// and what was pinned to it ran to the screen's edge. The row itself keeps its margins, so `sides` follows those.
@MainActor
class MarginedListCell: UICollectionViewListCell {
    final let sides = UILayoutGuide()
    private final lazy var leadingSide = sides.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
    private final lazy var trailingSide = contentView.trailingAnchor.constraint(equalTo: sides.trailingAnchor)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addLayoutGuide(sides)
        followMargins()
        NSLayoutConstraint.activate([leadingSide, trailingSide])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutMarginsDidChange() {
        super.layoutMarginsDidChange()
        followMargins()
    }

    private func followMargins() {
        let margins = directionalLayoutMargins
        if leadingSide.constant != margins.leading { leadingSide.constant = margins.leading }
        if trailingSide.constant != margins.trailing { trailingSide.constant = margins.trailing }
    }
}
