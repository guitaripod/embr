import UIKit

extension UIScrollView {
    /// Keeps iOS 26 from blurring and thinning out what this list shows near a bar, for a list that stands clear of the bars
    /// or in a bar's own row. A list turned upside down, as a chat is, needs it all the more: once the window has turned,
    /// UIKit (iOS 27.3) works its blur out from the wrong end and lays it over the whole list.
    func staysClearAtItsEdges() {
        guard #available(iOS 26.0, *) else { return }
        for effect in [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect] { effect.isHidden = true }
    }
}
