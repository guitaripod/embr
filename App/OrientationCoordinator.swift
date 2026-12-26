import UIKit

/// Every orientation is allowed on every device, and every screen is built for the shape of the
/// window it lands in. A phone on its side is a wide, short window: it keeps the tab bar and the
/// phone's navigation, lays its lists out in columns and turns pages that were vertical into
/// horizontal ones. Everything that depends on the idiom or the scene's orientation lives in this
/// file, so layout code can ask for room instead.
@MainActor
enum OrientationCoordinator {
    static var phoneMask: UIInterfaceOrientationMask = [.portrait, .landscapeLeft, .landscapeRight]

    /// The shortest side a phone-idiom window needs before the tablet arrangement fits: both
    /// displays of a foldable phone's inner screen clear it, a phone turned on its side does not.
    private static let tabletMinimumSide: CGFloat = 600
    /// A window this wide keeps a live-channel sidebar and enough content column beside it.
    private static let sidebarMinimumWidth: CGFloat = 780
    /// A window shorter than this has no page worth stacking: a phone on its side, and a foldable's
    /// outer display held the same way. Rows shorten, headers shrink and one column becomes several.
    nonisolated static let compactHeight: CGFloat = 520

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

    /// How the phone itself is held, or nil where it cannot tell, as when it lies flat. A phone whose rotation is locked
    /// says upright however it is held, which is also how the viewer wants its rooms.
    static var isHeldSideways: Bool? {
        let held = UIDevice.current.orientation // duo-audit:ignore orientation policy
        return held.isValidInterfaceOrientation ? held.isLandscape : nil
    }

    static func isLandscape(_ scene: UIWindowScene?) -> Bool {
        scene?.interfaceOrientation.isLandscape ?? false // duo-audit:ignore orientation policy
    }

    /// A window built sideways: wider than it is tall, and too short for a page that was designed
    /// upright. Read from the window's size, never from the device, so a split, a fold or a turn all
    /// land in the same answer.
    static func isSideways(_ size: CGSize) -> Bool {
        size.width > size.height && size.height < compactHeight
    }

    /// The same question asked of a trait collection, for layout closures that have nothing but
    /// traits to go on.
    static func isSideways(_ traits: UITraitCollection) -> Bool {
        traits.verticalSizeClass == .compact
    }

    static func rotate(_ scene: UIWindowScene, to orientations: UIInterfaceOrientationMask, onFailure: ((Error) -> Void)? = nil) {
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { error in // duo-audit:ignore orientation policy
            onFailure?(error)
        }
    }
}
