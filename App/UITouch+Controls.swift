import UIKit

@MainActor
extension UITouch {
    /// Whether the touch landed on a control or inside one, which gestures over the picture leave alone.
    var isOnControl: Bool {
        Self.isOnControl(view)
    }

    static func isOnControl(_ view: UIView?) -> Bool {
        var current = view
        while let candidate = current {
            if candidate is UIControl { return true }
            current = candidate.superview
        }
        return false
    }
}
