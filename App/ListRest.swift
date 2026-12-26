import UIKit

/// Keeps a list that was left at its top at its top. A page that hides the navigation bar changes the list's insets while
/// it is covered, and the list then came back a title's height down: the large title landed on the first rows and
/// folded away in front of the viewer. A regular-width window is left to UIKit: its bar comes back in place, and moving
/// the list there pulled the refresh spinner into view. A room can come and go before its view exists, when the app is
/// launched in the background and the rooms change once it is known who is signed in, so a page without a list yet has
/// nothing to keep.
@MainActor
final class ListRest {
    private var top: (offset: CGFloat, width: CGFloat)?

    func leaving(_ list: UIScrollView?) {
        guard let list else { return }
        let offset = list.contentOffset.y
        top = offset <= -list.adjustedContentInset.top + 1 ? (offset, list.bounds.width) : nil
    }

    /// Call from `viewWillAppear`: the bar comes back alongside the transition, and the list stands at its top from the first
    /// frame instead of coming down with the bar.
    func returning(_ list: UIScrollView?, with coordinator: UIViewControllerTransitionCoordinator?) {
        guard top != nil, let list, list.traitCollection.horizontalSizeClass == .compact else { return }
        restore(list)
        coordinator?.animate(alongsideTransition: { [weak self, weak list] _ in
            guard let self, let list else { return }
            self.restore(list)
            list.layer.removeAllAnimations()
        }, completion: { [weak self, weak list] context in
            guard let self, let list, !context.isCancelled else { return }
            self.restore(list)
            self.top = nil
        })
    }

    private func restore(_ list: UIScrollView) {
        guard let top, top.width == list.bounds.width, !list.isTracking, !list.isDecelerating else { return }
        guard list.contentOffset.y != top.offset else { return }
        list.contentOffset.y = top.offset
    }
}
