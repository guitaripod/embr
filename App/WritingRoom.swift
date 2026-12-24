import UIKit

/// How much height a page has left between its bar and the keyboard, for a page that takes what stands over its chat out of the
/// way while someone writes. It reads the keyboard's notices, because such a page must not own a keyboard guide: UIKit lays out
/// every view that owns one as another of them enters the window, as each chat does for its message field, and so laid out the
/// Chats room halfway through taking a chat in, with its column still without a place, and never came to rest.
@MainActor
final class WritingRoom {
    private weak var page: UIView?
    private let onMove: () -> Void
    private var keyboardFrame: CGRect?

    /// `onMove` runs inside the keyboard's own movement.
    init(on page: UIView, onMove: @escaping () -> Void) {
        self.page = page
        self.onMove = onMove
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillMove(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil) // duo-audit:ignore decides what steps aside over a chat; each chat's composer follows keyboardLayoutGuide
    }

    /// Nil while no keyboard stands at the page's foot.
    var height: CGFloat? {
        guard let page, let keyboardFrame, let screen = page.window?.windowScene?.screen else { return nil }
        let keyboard = page.convert(keyboardFrame, from: screen.coordinateSpace)
        guard keyboard.minY < page.bounds.maxY, keyboard.maxY >= page.bounds.maxY else { return nil }
        return keyboard.minY - page.safeAreaInsets.top
    }

    /// What a message field and three lines of chat need.
    static var needed: CGFloat { UIFontMetrics(forTextStyle: .body).scaledValue(for: 130) }

    @objc private func keyboardWillMove(_ notification: Notification) {
        guard let info = notification.userInfo,
              let frame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return } // duo-audit:ignore decides what steps aside over a chat; each chat's composer follows keyboardLayoutGuide
        keyboardFrame = frame
        let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let curve = info[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 7
        let options: UIView.AnimationOptions = [UIView.AnimationOptions(rawValue: curve << 16), .beginFromCurrentState, .allowUserInteraction]
        UIView.animate(withDuration: duration, delay: 0, options: options) { self.onMove() }
    }
}
