import UIKit

/// The buttons each room carries and the way out of the Clips room, which hides the tab bar behind
/// its tape and so needs its own.
extension RootTabBarController {
    /// Leaves the Clips room for the room the viewer came from.
    func leaveClipsRoom() {
        let target: Tab = lastRoom.flatMap { $0 == .clips ? nil : $0 } ?? (isLoggedIn ? .following : .top)
        select(target)
    }

    /// The gear opens Settings where Settings is not a tab, and the magnifier opens Search where
    /// Search is not on the bar: both are tools reached from wherever the viewer already is.
    func updateSettingsButtons() {
        for controller in [topNav, favoritesNav, chatsNav, searchNav, clipsNav] {
            applyRoomButtons(to: controller.viewControllers.first)
        }
        applyRoomButtons(to: followingNav?.viewControllers.first)
    }

    private func applyRoomButtons(to controller: UIViewController?) {
        guard let controller else { return }
        let search = searchButton()
        switch (settingsIsTab, controller is SearchViewController) {
        case (true, false): controller.navigationItem.leftBarButtonItems = [search]
        case (false, false): controller.navigationItem.leftBarButtonItems = [settingsButton(), search]
        default: controller.navigationItem.leftBarButtonItem = settingsIsTab ? nil : settingsButton()
        }
    }

    private func searchButton() -> UIBarButtonItem {
        UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction(title: String(localized: "Search")) { [weak self] _ in
            self?.select(.search)
            (self?.searchNav.viewControllers.first as? SearchViewController)?.focusSearchField()
        })
    }
}
