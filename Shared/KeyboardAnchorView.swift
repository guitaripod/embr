#if os(iOS)
import MidgarCore
import UIKit

/// An invisible view that fills a page and lends it its keyboard layout guide, `keyboardTop`, which keeps following the
/// keyboard when the page's own would not. Turning an iPad moves the whole page about inside its window, and UIKit then
/// cuts the guides of the views in it loose from the window's guide and never ties them again, since the views never
/// left the window: whatever stood on the guide went to the top of the page and stayed there. This view notices its
/// guide is loose and leaves the window for a moment by itself, which ties the guide again and leaves the page, its
/// first responder and the keyboard alone.
final class KeyboardAnchorView: UIView {
    private var tieQueued = false
    private var triedToTie = false

    var keyboardTop: NSLayoutYAxisAnchor { keyboardLayoutGuide.topAnchor }

    /// A guide tied to the window's is as wide as the window; one cut loose has no size at all.
    private var isLoose: Bool {
        window != nil && bounds.width > 0 && keyboardLayoutGuide.layoutFrame.width == 0
    }

    /// Puts the anchor behind everything in the page, filling it. Without a keyboard its guide rests on the page's bottom
    /// edge, or on the safe area's when asked.
    init(filling page: UIView, restsOnSafeArea: Bool = false) {
        super.init(frame: page.bounds)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        translatesAutoresizingMaskIntoConstraints = false
        keyboardLayoutGuide.usesBottomSafeArea = restsOnSafeArea
        page.insertSubview(self, at: 0)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: page.topAnchor),
            leadingAnchor.constraint(equalTo: page.leadingAnchor),
            trailingAnchor.constraint(equalTo: page.trailingAnchor),
            bottomAnchor.constraint(equalTo: page.bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard isLoose else {
            triedToTie = false
            return
        }
        guard !tieQueued, !triedToTie else { return }
        tieQueued = true
        DispatchQueue.main.async { [weak self] in self?.tieAgain() }
    }

    /// Runs after the layout pass that found the guide loose, once each time it comes loose. The page's constraints on
    /// the anchor and its guide go as it leaves and are put back as they were.
    private func tieAgain() {
        tieQueued = false
        guard isLoose, let page = superview, let index = page.subviews.firstIndex(of: self) else { return }
        let held = page.constraints.filter { holds($0.firstItem) || holds($0.secondItem) }
        removeFromSuperview()
        page.insertSubview(self, at: index)
        NSLayoutConstraint.activate(held)
        page.layoutIfNeeded()
        triedToTie = isLoose
        MidgarLog.notice("Keyboard guide came loose and was tied again: \(!isLoose)", category: .ui)
    }

    private func holds(_ item: AnyObject?) -> Bool {
        item === self || item === keyboardLayoutGuide
    }
}
#endif
