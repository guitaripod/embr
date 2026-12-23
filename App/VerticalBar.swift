import UIKit

extension UICollectionView {
    /// Lets what scrolls sideways in this list run on under bars that stand beside the page, instead of ending in a hard edge
    /// where they begin. The list itself, pinned to the safe area, keeps beside them.
    func runsUnderSideBars() {
        clipsToBounds = false
    }
}

/// Whether the system draws this window's bars down a side edge instead of across its top and
/// bottom, which an iPhone Duo does on its outer display and on its inner display held sideways.
/// Read from the traits, never from the device: one window gains and loses the bar by folding,
/// turning or sharing the screen.
enum VerticalBar {
    /// How far in from its corner an iPhone Duo's camera reaches on a display whose bars stand at the side.
    private static let cameraCorner: CGFloat = 84

    static func isPresent(in traits: UITraitCollection?) -> Bool {
        guard #available(iOS 27.1, *), let traits else { return false }
        return traits.verticalBarEdge == .leading || traits.verticalBarEdge == .trailing
    }

    /// Whether `picture` passes between the corners of `window`, both in the window's coordinates. Beside the bars the camera
    /// is in a corner, never halfway down, so nothing covers such a picture even at the window's very edge.
    static func passesCorners(_ picture: CGRect, of window: CGRect) -> Bool {
        picture.minY - window.minY >= cameraCorner && window.maxY - picture.maxY >= cameraCorner
    }

    /// Calls `changed` whenever a trait that can move this controller's bars changes.
    @MainActor
    static func observe<Controller: UIViewController>(
        _ controller: Controller, _ changed: @escaping @MainActor (Controller) -> Void
    ) {
        guard #available(iOS 27.1, *) else { return }
        controller.registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) {
            (observed: Controller, _: UITraitCollection) in
            MainActor.assumeIsolated { changed(observed) }
        }
    }
}
