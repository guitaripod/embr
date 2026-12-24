import Testing
import UIKit

@testable import Embr

/// An iPad's rooms step aside for a picture that has the window to itself, and come back as soon as it has not: when its page
/// goes, and also while the page stays and sets the picture beside the chat again.
@MainActor
@Suite(.enabled(if: UIDevice.current.userInterfaceIdiom == .pad))
struct RoomBarsTests {
    private final class Stage: UIViewController, PlaybackPage, WindowTaking {
        var takesWindow = true
    }

    private static func rooms(with stage: Stage) throws -> RootTabBarController {
        let rooms = RootTabBarController()
        rooms.traitOverrides.horizontalSizeClass = .regular
        rooms.loadViewIfNeeded()
        try #require(rooms.selectedNavigationController).pushViewController(stage, animated: false)
        return rooms
    }

    private static func nextTurn() async {
        await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
    }

    @Test func theRoomsReturnWhenAPictureLeavesFullScreenForItsPlaceBesideTheChat() async throws {
        let stage = Stage()
        let rooms = try Self.rooms(with: stage)
        rooms.beginPlayback()
        #expect(rooms.isTabBarHidden)
        stage.takesWindow = false
        rooms.endPlayback()
        await Self.nextTurn()
        #expect(!rooms.isTabBarHidden)
    }

    @Test func theRoomsStayAwayWhileThePictureHasTheWindow() async throws {
        let stage = Stage()
        let rooms = try Self.rooms(with: stage)
        rooms.beginPlayback()
        rooms.endPlayback()
        await Self.nextTurn()
        #expect(rooms.isTabBarHidden)
        rooms.selectedNavigationController?.popViewController(animated: false)
        rooms.endPlayback()
        await Self.nextTurn()
        #expect(!rooms.isTabBarHidden)
    }

    @Test func aPictureThatOpensBesideItsChatLeavesTheRooms() throws {
        let stage = Stage()
        let rooms = try Self.rooms(with: stage)
        rooms.beginPlayback(keepsRails: true)
        #expect(!rooms.isTabBarHidden)
    }
}
