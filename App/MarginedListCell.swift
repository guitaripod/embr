import UIKit

extension UICollectionViewListCell {
    /// Draws the line under the row from where its words begin to where its content ends. Left to itself the line stops short
    /// on a phone held sideways: UIKit takes what covers the list's side off the row's trailing margin once more, although
    /// the row already stands beside it (iOS 27.3).
    final func drawDivider(from words: UIView) {
        NSLayoutConstraint.activate([
            separatorLayoutGuide.leadingAnchor.constraint(equalTo: words.leadingAnchor),
            separatorLayoutGuide.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
        ])
    }
}

/// A list row without accessories whose content stands between the row's own margins. The view inside a row takes its
/// margins from the row, but UIKit drops the trailing one of a row it moves a few points while the list settles (iOS 27.3),
/// and what was pinned to it ran to the screen's edge. The row itself keeps its margins, so `sides` follows those, without what
/// covers the row's sides: UIKit insets the view inside a row by that already.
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

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        followMargins()
    }

    private func followMargins() {
        let left = layoutMargins.left - safeAreaInsets.left, right = layoutMargins.right - safeAreaInsets.right
        let isMirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let margins = (leading: isMirrored ? right : left, trailing: isMirrored ? left : right)
        if leadingSide.constant != margins.leading { leadingSide.constant = margins.leading }
        if trailingSide.constant != margins.trailing { trailingSide.constant = margins.trailing }
    }
}
