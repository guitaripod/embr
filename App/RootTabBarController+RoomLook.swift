import UIKit

/// The colors a room gives the bars round it while it is in front.
struct RoomLook: Equatable {
    var appearance: UIUserInterfaceStyle
    var accent: UIColor?
    var onAccent: UIColor?
}

extension RootTabBarController {
    /// Dresses the tab bar, what is folded into it and the stream that plays on it in a room's look, or in the app's own
    /// again.
    func wear(_ look: RoomLook?) {
        guard look != roomLook else { return }
        roomLook = look
        let appearance = look?.appearance ?? .unspecified
        for holder in barHolders {
            holder.overrideUserInterfaceStyle = appearance
            holder.tintColor = look?.accent
        }
        tabBar.overrideUserInterfaceStyle = appearance
        floatingPlayer.view.overrideUserInterfaceStyle = appearance
        applyBarAppearance()
    }

    /// The views that carry the bar's glass and what is folded into it, an iPad's bar at the top and its sidebar:
    /// everything that lies over the room rather than under it.
    private var barHolders: [UIView] {
        guard let room = selectedViewController?.viewIfLoaded else { return [] }
        return view.subviews.filter { !room.isDescendant(of: $0) && $0 !== floatingPlayer.view }
    }
}
