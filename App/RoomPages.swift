import UIKit

/// A screen that plays video: the iPad hides its tab bar and sidebar while one is on top.
@MainActor
protocol PlaybackPage: AnyObject {}

extension ChannelViewController: PlaybackPage {}
extension VideoViewController: PlaybackPage {}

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
