import UIKit

extension UIView {
    /// The safe area beside the buttons a smaller iPad window has in its own top corner, for controls that stand there too.
    var besideWindowControls: UILayoutGuide {
        guard #available(iOS 26.0, *) else { return safeAreaLayoutGuide }
        return layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
    }
}

/// How much of the picture's left or right a chat card lies over, and how much it leaves free, in points.
struct PictureCover: Equatable {
    var left: CGFloat = 0
    var right: CGFloat = 0
    var free: CGFloat = .infinity
}

/// The part of the player its controls stand in: inside the safe area and beside the chat card that full screen's Overlay
/// layout lays over the picture, so nothing a finger needs ends up under the chat.
@MainActor
final class PlayerRoom: UILayoutGuide {
    /// Room for every button of the bottom bar set close together. Beside a wider card the controls take the whole player.
    private static let least: CGFloat = 250
    private static let gap: CGFloat = 4

    private var left: NSLayoutConstraint?
    private var right: NSLayoutConstraint?
    private var cover = PictureCover()

    func install(in view: UIView) {
        view.addLayoutGuide(self)
        let left = leftAnchor.constraint(greaterThanOrEqualTo: view.leftAnchor)
        let right = rightAnchor.constraint(lessThanOrEqualTo: view.rightAnchor)
        let pulls = [leftAnchor.constraint(equalTo: view.leftAnchor), rightAnchor.constraint(equalTo: view.rightAnchor)]
        pulls.forEach { $0.priority = .required - 1 }
        NSLayoutConstraint.activate(pulls + [
            left, right,
            leftAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leftAnchor),
            rightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.rightAnchor),
            topAnchor.constraint(equalTo: view.topAnchor),
            bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        (self.left, self.right) = (left, right)
    }

    func setCover(_ cover: PictureCover) {
        guard cover != self.cover else { return }
        self.cover = cover
        let fits = cover.free >= Self.least
        left?.constant = fits && cover.left > 0 ? cover.left + Self.gap : 0
        right?.constant = fits && cover.right > 0 ? -cover.right - Self.gap : 0
        owningView?.setNeedsLayout()
    }
}
