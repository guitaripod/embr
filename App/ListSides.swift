import UIKit

extension NSLayoutConstraint {
    /// Holds a column to its page's width ahead of the words in it. At `.defaultHigh` the two weigh the same, and one long
    /// name pushes the column to the page's edges instead of being wrapped or cut.
    func aheadOfWords() -> NSLayoutConstraint {
        priority = .defaultHigh + 1
        return self
    }
}

extension UIScrollView {
    /// Makes what a page scrolls as wide as the page, for a column that is held to the page's own sides. Left without a width
    /// the content is zero points wide: a finger scrolls it all the same, but UIKit passes over every call to bring a part of
    /// it into view, such as the field a keyboard covers.
    func upAndDownOnly() -> NSLayoutConstraint {
        contentLayoutGuide.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor)
    }
}

/// How the list of a room stands between the sides of its page.
extension UICollectionView {
    /// Holds the list beside whatever covers one side of `page`, an iPad's sidebar or an iPhone Duo's bars, and lets it reach
    /// both edges where as much is covered on either side, as a phone held sideways does for its camera. Its rows keep to the
    /// safe area through the layout either way. What reaches the edges is the frosted strip UIKit draws under the navigation
    /// bar: it is exactly as wide as the list, and beside the camera it ended in two hard edges.
    func constraintsToSides(of page: UIView) -> [NSLayoutConstraint] {
        let edges = [leadingAnchor.constraint(equalTo: page.leadingAnchor), trailingAnchor.constraint(equalTo: page.trailingAnchor)]
        edges.forEach { $0.priority = .defaultHigh }
        return edges + [
            centerXAnchor.constraint(equalTo: page.safeAreaLayoutGuide.centerXAnchor),
            leadingAnchor.constraint(greaterThanOrEqualTo: page.leadingAnchor),
            trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor),
        ]
    }

    /// Lets what scrolls sideways in this list run on under bars that stand beside the page, instead of ending in a hard edge
    /// where they begin. The list itself keeps beside them.
    func runsUnderSideBars() {
        clipsToBounds = false
    }

    /// Gives a list the margins of the page it stands in. A page calls this whenever it lays out its views.
    ///
    /// UIKit hands margins down to a view that preserves its superview's, but as a push ends beside something that covers the
    /// page's side it works them out once more as if the list reached the page's edge: that side counted twice, and every row
    /// ended that far from the edge.
    func takePageMargins() {
        guard let page = superview else { return }
        let left = page.layoutMargins.left - page.safeAreaInsets.left, right = page.layoutMargins.right - page.safeAreaInsets.right
        let own = (left: layoutMargins.left - safeAreaInsets.left, right: layoutMargins.right - safeAreaInsets.right)
        guard abs(own.left - left) > 0.5 || abs(own.right - right) > 0.5 else { return }
        layoutMargins = UIEdgeInsets(top: 0, left: left, bottom: 0, right: right)
    }
}
