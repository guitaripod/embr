import UIKit

/// How a card answers a finger: it sinks at once and springs back when let go. Every card in the app presses the same
/// way, and under Reduce Motion it only dims.
@MainActor
enum PressFeedback {
    static func apply(_ pressed: Bool, to view: UIView, scale: CGFloat = 0.97, dimming: CGFloat = 0.85) {
        let changes = {
            view.transform = pressed && !Motion.reduced ? CGAffineTransform(scaleX: scale, y: scale) : .identity
            view.alpha = pressed ? dimming : 1
        }
        let options: UIView.AnimationOptions = [.allowUserInteraction, .beginFromCurrentState]
        guard !pressed, !Motion.reduced else {
            UIView.animate(withDuration: 0.12, delay: 0, options: options.union(.curveEaseOut), animations: changes)
            return
        }
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.68, initialSpringVelocity: 0, options: options, animations: changes)
    }

    static func reset(_ view: UIView) {
        view.transform = .identity
        view.alpha = 1
    }
}
