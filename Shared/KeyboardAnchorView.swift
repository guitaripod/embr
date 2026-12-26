#if os(iOS)
import MidgarCore
import UIKit

/// An invisible view that fills a page and lends it its keyboard layout guide, `keyboardTop`, which keeps following the
/// keyboard when the page's own would not. Turning an iPad moves the whole page about inside its window, and UIKit then
/// cuts the guides of the views in it loose from the window's guide and never ties them again, since the views never
/// left the window: whatever stood on the guide went to the top of the page and stayed there. This view notices its
/// guide is loose and leaves the window for a moment by itself, which ties the guide again and leaves the page, its
/// first responder and the keyboard alone.
///
/// UIKit lays out only the view a guide belongs to inside the keyboard's animation, and here that is not the page, whose
/// views used to jump to where the keyboard would be before it had moved at all. So the anchor lays its page out itself
/// as the keyboard starts, when the guide already holds the keyboard's next place and its animation is open.
final class KeyboardAnchorView: UIView {
    /// How the keyboard is moving, to move something else along with it.
    @MainActor
    struct Move {
        let duration: TimeInterval
        let curve: UIView.AnimationOptions
        let began = CACurrentMediaTime()

        /// Whether the keyboard has only just started, so what joins it now still keeps level with it.
        var isFresh: Bool { CACurrentMediaTime() - began < 0.1 }

        func animate(_ changes: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
            UIView.animate(withDuration: duration, delay: 0, options: [curve, .beginFromCurrentState, .allowUserInteraction], animations: changes, completion: completion)
        }
    }

    /// Told as the keyboard starts to move, before the page is laid out, so the page can change what stands on the
    /// guide in the same motion.
    var onMove: ((Move) -> Void)?
    private(set) var latestMove: Move?
    private var tieQueued = false
    private var triedToTie = false

    var keyboardTop: NSLayoutYAxisAnchor { keyboardLayoutGuide.topAnchor }

    /// Whether a keyboard covers part of the page, or is about to.
    var isLifted: Bool {
        window != nil && keyboardLayoutGuide.layoutFrame.width > 0 && keyboardLayoutGuide.layoutFrame.minY < bounds.maxY - 1
    }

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
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillMove(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil) // duo-audit:ignore only times the layout to the keyboard's; the page stands on keyboardLayoutGuide
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func keyboardWillMove(_ notification: Notification) {
        guard window != nil, let page = superview, let info = notification.userInfo else { return }
        tieIfLoose()
        let curve = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        let move = Move(
            duration: (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0,
            curve: UIView.AnimationOptions(rawValue: curve << 16)
        )
        latestMove = move
        onMove?(move)
        guard move.duration > 0 else { return }
        move.animate { page.layoutIfNeeded() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        tieIfLoose()
    }

    /// Looked at with every layout of the anchor and every move of the keyboard, since a turn can cut the guide loose after
    /// the last layout of the page.
    private func tieIfLoose() {
        guard isLoose else {
            triedToTie = false
            return
        }
        guard !tieQueued, !triedToTie else { return }
        tieQueued = true
        DispatchQueue.main.async { [weak self] in self?.tieAgain() }
    }

    /// Runs after the pass that found the guide loose, once each time it comes loose. The page's constraints on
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
