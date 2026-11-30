import UIKit

/// The phone browses in portrait and turns to landscape only while a video is on screen. iPad
/// windows resize freely, so every orientation is always allowed there. Everything that depends on
/// the idiom or the scene's orientation lives in this file, so layout code can ask for room instead.
@MainActor
enum OrientationCoordinator {
    static var phoneMask: UIInterfaceOrientationMask = [.portrait, .landscapeLeft, .landscapeRight]

    /// The shortest side a phone-idiom window needs before the tablet arrangement fits: both
    /// displays of a foldable phone's inner screen clear it, a phone turned on its side does not.
    private static let tabletMinimumSide: CGFloat = 600
    /// A window this wide keeps a live-channel sidebar and enough content column beside it.
    private static let sidebarMinimumWidth: CGFloat = 780

    static var mask: UIInterfaceOrientationMask {
        isPhone ? phoneMask : .all
    }

    /// The orientation policy's device check, and the only one layout code may not use: an iPhone
    /// Duo's inner display is laid out from the room it has, like an iPad window.
    static var isPhone: Bool {
        UIDevice.current.userInterfaceIdiom == .phone // duo-audit:ignore orientation policy
    }

    /// Whether a window of this size is laid out like an iPad window: side by side columns, cards,
    /// fullscreen by hiding chrome rather than by turning the device. Decided from the room there
    /// is, never from the model, so an iPad in a narrow split and a foldable's outer display both
    /// get the compact arrangement.
    static func usesTabletLayout(for size: CGSize) -> Bool {
        min(size.width, size.height) >= tabletMinimumSide
    }

    /// A tablet-shaped window with room for a sidebar beside its content: the live-channel rail on
    /// iPad, and on a foldable's inner display when it is wide enough to keep a card column too.
    static func hasRoomForSidebar(in size: CGSize) -> Bool {
        usesTabletLayout(for: size) && size.width >= sidebarMinimumWidth
    }

    static func isLandscape(_ scene: UIWindowScene?) -> Bool {
        scene?.interfaceOrientation.isLandscape ?? false // duo-audit:ignore orientation policy
    }

    static func rotate(_ scene: UIWindowScene, to orientations: UIInterfaceOrientationMask, onFailure: ((Error) -> Void)? = nil) {
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { error in // duo-audit:ignore orientation policy
            onFailure?(error)
        }
    }
}
