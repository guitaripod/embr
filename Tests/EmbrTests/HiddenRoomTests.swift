import Testing
import UIKit

@testable import Embr

/// Launched in the background the app builds its rooms and shows none of them, and the room in front changes once it is
/// known who is signed in: a room is then left that nobody ever saw.
@MainActor
struct HiddenRoomTests {
    @Test func aRoomWithoutItsViewCanBeLeft() {
        let rooms: [UIViewController] = [
            ClipsViewController(), FollowingViewController(), FavoritesViewController(), LibraryViewController(), TopViewController(),
            ChatsViewController(), SearchViewController(), SettingsViewController(),
        ]
        for room in rooms {
            room.viewWillDisappear(false)
            room.viewDidDisappear(false)
            #expect(!room.isViewLoaded, "\(type(of: room))")
        }
    }

    @Test func theRoomInFrontChangesBeforeAnyoneSawIt() {
        let front = TopViewController()
        let rooms = UITabBarController()
        rooms.setViewControllers([UINavigationController(rootViewController: front), UIViewController()], animated: false)
        rooms.beginAppearanceTransition(true, animated: false)
        rooms.endAppearanceTransition()
        #expect(!front.isViewLoaded)
        rooms.selectedIndex = 1
        #expect(rooms.selectedIndex == 1)
    }
}
