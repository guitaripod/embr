import UIKit

/// A screen that plays video: the iPad hides its tab bar and sidebar while one is on top.
@MainActor
protocol PlaybackPage: AnyObject {}

extension ChannelViewController: PlaybackPage {}
extension VideoViewController: PlaybackPage {}

/// A page that may give its picture the whole window, which the app's own bars then leave to it. `takesWindow(at:)` is what
/// it will do in a window of another size, asked as an iPad turns and before the page has been laid out for it.
@MainActor
protocol WindowTaking: AnyObject {
    var takesWindow: Bool { get }
    func takesWindow(at size: CGSize) -> Bool
}

extension WindowTaking {
    func takesWindow(at size: CGSize) -> Bool { takesWindow }
}

extension ChannelViewController: WindowTaking {
    var takesWindow: Bool { currentLayout.arrangement != .sideBySide }

    func takesWindow(at size: CGSize) -> Bool { layoutState(for: size).arrangement != .sideBySide }
}

extension VideoViewController: WindowTaking {
    var takesWindow: Bool { isStandalone }
}

extension VODViewController: WindowTaking {
    var takesWindow: Bool { isFullscreenApplied }
}

@MainActor
protocol ScrollsToTop: AnyObject {
    func scrollToTop()
}

extension ClipsViewController: ScrollsToTop {}
extension FollowingViewController: ScrollsToTop {}
extension FavoritesViewController: ScrollsToTop {}
extension LibraryViewController: ScrollsToTop {}
extension TopViewController: ScrollsToTop {}
extension SearchViewController: ScrollsToTop {}
