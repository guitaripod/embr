import UIKit

extension UIView {
    /// The safe area beside the buttons a smaller iPad window has in its own top corner, for controls that stand there too.
    var besideWindowControls: UILayoutGuide {
        guard #available(iOS 26.0, *) else { return safeAreaLayoutGuide }
        return layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
    }
}

/// The strip along a page's top edge where its first row of buttons stands. Their place beside a window's own buttons is
/// asked of the strip, since for a whole page the same guide steps in from the display's round corners as well.
final class HeadStrip: UIView {
    private static let height: CGFloat = 52
    /// Less than the row's own margin, so that a corner which is only round moves nothing.
    private static let gap: CGFloat = 4

    init(in page: UIView) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false
        page.insertSubview(self, at: 0)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: page.safeAreaLayoutGuide.topAnchor),
            leadingAnchor.constraint(equalTo: page.leadingAnchor),
            trailingAnchor.constraint(equalTo: page.trailingAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Keeps `first`, which begins the row, beside the window's own buttons where it has any.
    func keepsClear(_ first: UIView) -> NSLayoutConstraint {
        first.leadingAnchor.constraint(greaterThanOrEqualTo: besideWindowControls.leadingAnchor, constant: Self.gap)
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
    private static let least: CGFloat = 256
    private static let gap: CGFloat = 4

    /// What stands in the middle is centered on this: on the picture, even where a column of buttons takes one side of the
    /// safe area, and beside a chat card on the room that is left.
    let axis = UILayoutGuide()

    private var left: NSLayoutConstraint?
    private var right: NSLayoutConstraint?
    private var onPicture: NSLayoutConstraint?
    private var besideCard: NSLayoutConstraint?
    private var cover = PictureCover()

    func install(in view: UIView) {
        view.addLayoutGuide(self)
        view.addLayoutGuide(axis)
        let left = leftAnchor.constraint(greaterThanOrEqualTo: view.leftAnchor)
        let right = rightAnchor.constraint(lessThanOrEqualTo: view.rightAnchor)
        let pulls = [leftAnchor.constraint(equalTo: view.leftAnchor), rightAnchor.constraint(equalTo: view.rightAnchor)]
        pulls.forEach { $0.priority = .required - 1 }
        let onPicture = axis.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        NSLayoutConstraint.activate(pulls + [
            left, right, onPicture,
            leftAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leftAnchor),
            rightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.rightAnchor),
            topAnchor.constraint(equalTo: view.topAnchor),
            bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        (self.left, self.right) = (left, right)
        (self.onPicture, besideCard) = (onPicture, axis.centerXAnchor.constraint(equalTo: centerXAnchor))
    }

    func setCover(_ cover: PictureCover) {
        guard cover != self.cover else { return }
        self.cover = cover
        let fits = cover.free >= Self.least
        left?.constant = fits && cover.left > 0 ? cover.left + Self.gap : 0
        right?.constant = fits && cover.right > 0 ? -cover.right - Self.gap : 0
        let isBeside = fits && max(cover.left, cover.right) > 0
        (isBeside ? onPicture : besideCard)?.isActive = false
        (isBeside ? besideCard : onPicture)?.isActive = true
        owningView?.setNeedsLayout()
    }
}
