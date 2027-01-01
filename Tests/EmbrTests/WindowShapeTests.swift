import Testing
import UIKit

@testable import Embr

/// An iPad's window that goes between the sidebar and a phone's width while something is under way. Every one of these ended
/// the app, so a failure here is a crash of the test host.
@MainActor
@Suite(.serialized, .enabled(if: UIDevice.current.userInterfaceIdiom == .pad))
struct WindowShapeTests {
    private static let wide = CGSize(width: 1180, height: 820)
    private static let narrow = CGSize(width: 375, height: 820)

    private let window: UIWindow
    private let rooms = RootTabBarController()

    init() throws {
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = rooms
        window.isHidden = false
        resize(to: Self.wide)
    }

    private func resize(to size: CGSize) {
        window.frame = CGRect(origin: .zero, size: size)
        window.layoutIfNeeded()
    }

    /// Signs in once the account has said that nobody is, which would sign the rooms out again.
    private func signIn() async throws {
        try await Task.sleep(for: .milliseconds(60))
        rooms.isLoggedIn = true
        rooms.rebuildTabs()
        window.layoutIfNeeded()
    }

    private func settle(until ready: () -> Bool) async throws {
        for _ in 0 ..< 100 where !ready() {
            try await Task.sleep(for: .milliseconds(20))
            window.layoutIfNeeded()
        }
        #expect(ready())
    }

    /// Crash 71fb4044264e286f: UIKit laid the window out while it put the fifth room and those after it behind More, and the
    /// bar's own five rooms were set in the middle of that.
    @Test(arguments: [RootTabBarController.Tab.top, .chats, .search, .settings])
    func aWindowShrinksWhileAChannelSlidesIn(over room: RootTabBarController.Tab) async throws {
        try await signIn()
        rooms.select(room)
        window.layoutIfNeeded()
        rooms.openChannel(id: "1", login: "moss", name: "Moss", animated: true)
        try await Task.sleep(for: .milliseconds(30))
        resize(to: Self.narrow)
        #expect(!rooms.usesSidebar)
        #expect(rooms.tabs.count == 5)
        let shown = try #require(rooms.selectedTab)
        #expect(rooms.tabs.contains { $0 === shown })
        window.isHidden = true
    }

    @Test(arguments: [false, true])
    func settingsOpenInANarrowWindowBecomeARoomWhenItGrows(once settled: Bool) async throws {
        resize(to: Self.narrow)
        rooms.select(.settings)
        if settled { try await Task.sleep(for: .milliseconds(900)) }
        #expect(rooms.settingsNavigationController.presentingViewController != nil)
        resize(to: Self.wide)
        try await settle { rooms.usesSidebar && rooms.selectedRoom == .settings }
        #expect(rooms.settingsNavigationController.presentingViewController == nil)
        window.isHidden = true
    }

    @Test func settingsOpenAfterTheSidebarWentAway() async throws {
        rooms.select(.settings)
        window.layoutIfNeeded()
        rooms.select(.top)
        resize(to: Self.narrow)
        rooms.select(.settings)
        #expect(rooms.settingsNavigationController.presentingViewController != nil)
        rooms.dismiss(animated: false)
        window.isHidden = true
    }

    @Test func aRoomThatSigningOutTookAwayLeavesTopInFront() async throws {
        try await signIn()
        let following = try #require(rooms.uiTab(for: .following))
        rooms.isLoggedIn = false
        rooms.rebuildTabs()
        rooms.commitRoom(following)
        #expect(rooms.selectedRoom == .top)
        window.isHidden = true
    }
}
