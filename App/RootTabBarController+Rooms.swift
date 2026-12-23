import EmbrCore
import UIKit

/// The buttons each room carries and the way out of the Clips room, which hides the tab bar behind
/// its tape and so needs its own.
extension RootTabBarController {
    #if DEBUG
    /// The tab bar's rooms for `signedIn` with Clips shown or hidden, without loading the window.
    func barTabIDs(signedIn: Bool, showsClips: Bool) -> [String] {
        isLoggedIn = signedIn
        usesSidebar = false
        settings.update { $0.showClipsTab = showsClips ? nil : false }
        showsClipsTabApplied = showsClips
        followingTab = nil
        followingNav = nil
        return assembledTabs().map { shown in tab(of: shown)?.rawValue ?? shown.identifier }
    }
    #endif

    /// Follows the tabs the viewer lets the main screen show: hiding Clips takes it off the bar and
    /// the sidebars, and gives its place to Search beside the rooms that remain.
    func observeTabSettings() {
        showsClipsTabApplied = settings.current.showsClipsTabEnabled
        settings.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] next in
                MainActor.assumeIsolated { self?.applyTabSettings(next) }
            }
            .store(in: &cancellables)
    }

    private func applyTabSettings(_ next: Settings) {
        let shows = next.showsClipsTabEnabled
        guard shows != showsClipsTabApplied else { return }
        showsClipsTabApplied = shows
        let wasClips = selectedRoom == .clips
        rebuildTabs()
        guard wasClips else { return }
        let fallback: Tab = isLoggedIn ? .following : .top
        if let target = uiTab(for: fallback), tabs.contains(where: { $0 === target }) {
            selectedTab = target
            layOutColumn()
            phoneSidebar.leave()
        }
    }

    /// Leaves the Clips room for the room the viewer came from.
    func leaveClipsRoom() {
        select(clipsReturnRoom)
    }

    /// Leaves the Clips room on a clip's channel: the channel page is put on the room the viewer came
    /// from while the gate is closed, so the gate opens onto it rather than onto the room and a push.
    func leaveClipsRoom(openingChannel link: ClipChannelLink) {
        guard let target = uiTab(for: clipsReturnRoom), tabs.contains(where: { $0 === target }) else { return }
        leaveClipsRoom(to: target) { [weak self] in
            self?.openChannel(id: link.id, login: link.login, name: link.name, animated: false)
        }
    }

    private var clipsReturnRoom: Tab {
        lastRoom.flatMap { $0 == .clips ? nil : $0 } ?? (isLoggedIn ? .following : .top)
    }

    /// The gear opens Settings where Settings is not a tab, and the magnifier opens Search where
    /// Search is not on the bar: both are tools reached from wherever the viewer already is.
    func updateSettingsButtons() {
        for controller in [topNav, favoritesNav, libraryNav, chatsNav, searchNav, clipsNav] {
            applyRoomButtons(to: controller.viewControllers.first)
        }
        applyRoomButtons(to: followingNav?.viewControllers.first)
    }

    private func applyRoomButtons(to controller: UIViewController?) {
        guard let controller else { return }
        var items: [UIBarButtonItem] = []
        if !settingsIsTab { items.append(settingsButton()) }
        if !hasSearchTab, !(controller is SearchViewController) { items.append(searchButton()) }
        controller.navigationItem.leftBarButtonItems = items.isEmpty ? nil : items
    }

    private func searchButton() -> UIBarButtonItem {
        UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction(title: String(localized: "Search")) { [weak self] _ in
            self?.showSearch()
        })
    }

    var hasSearchTab: Bool {
        guard let target = uiTab(for: .search) else { return false }
        return tabs.contains { $0 === target }
    }

    /// Opens a place that is not a tab here: Settings behind the gear, Search and the Library pushed on the room in
    /// front. True when it was one of them.
    func openOffTheBar(_ tab: Tab) -> Bool {
        switch tab {
        case .settings where !settingsIsTab: presentSettings()
        case .search where !hasSearchTab: showSearch()
        case .library where !hasLibraryTab: showLibrary()
        default: return false
        }
        return true
    }

    var hasLibraryTab: Bool {
        guard let target = uiTab(for: .library) else { return false }
        return tabs.contains { $0 === target }
    }

    /// Opens the Library where its room is not on the bar (a signed-in phone with Clips leaves it to the sidebar): it
    /// is pushed on the room in front, as Search is, after the Clips room hands the window back.
    func showLibrary() {
        phoneSidebar.leave()
        if selectedRoom == .clips {
            guard let target = uiTab(for: clipsReturnRoom), tabs.contains(where: { $0 === target }) else { return }
            leaveClipsRoom(to: target) { [weak self] in self?.pushLibrary(animated: false) }
            return
        }
        pushLibrary(animated: true)
    }

    private func pushLibrary(animated: Bool) {
        guard let navigation = selectedNavigationController else { return }
        if let open = navigation.viewControllers.last(where: { $0 is LibraryViewController }) {
            navigation.popToViewController(open, animated: animated)
            return
        }
        navigation.pushViewController(LibraryViewController(), animated: animated)
    }

    /// Opens Search with its field ready. Where Search is a tab it is selected; on a signed-in phone's bar it is a
    /// tool, so it is pushed on the room in front and a result opens there with Back returning to where the viewer
    /// was. The Clips room has no navigation to push on, so it hands the window back to the room it came from first.
    func showSearch() {
        phoneSidebar.leave()
        if hasSearchTab {
            select(.search)
            (searchNav.viewControllers.first as? SearchViewController)?.focusSearchField()
            return
        }
        if selectedRoom == .clips {
            guard let target = uiTab(for: clipsReturnRoom), tabs.contains(where: { $0 === target }) else { return }
            leaveClipsRoom(to: target) { [weak self] in self?.pushSearch(animated: false) }
            return
        }
        pushSearch(animated: true)
    }

    private func pushSearch(animated: Bool) {
        guard let navigation = selectedNavigationController else { return }
        if let open = navigation.viewControllers.last(where: { $0 is SearchViewController }) as? SearchViewController {
            open.focusSearchField()
            return
        }
        let search = SearchViewController()
        navigation.pushViewController(search, animated: animated)
        guard let coordinator = navigation.transitionCoordinator else {
            search.focusSearchField()
            return
        }
        coordinator.animate(alongsideTransition: nil) { context in
            guard !context.isCancelled else { return }
            search.focusSearchField()
        }
    }

    func openChannel(id: String, login: String, name: String, animated: Bool = true) {
        phoneSidebar.leave()
        guard let navigation = selectedNavigationController else { return }
        let channel = ChannelInfo(
            id: id,
            broadcasterLogin: login,
            broadcasterName: name,
            gameID: "",
            gameName: "",
            title: "",
            language: "",
            tags: [],
            isLive: true
        )
        if let current = navigation.topViewController as? ChannelViewController {
            guard current.broadcasterID != id else { return }
            var stack = navigation.viewControllers
            stack.removeLast()
            stack.append(ChannelViewController(channel: channel))
            navigation.setViewControllers(stack, animated: animated)
            return
        }
        navigation.pushViewController(ChannelViewController(channel: channel), animated: animated)
    }

    /// A row of the sidebar's own sections opens where it belongs: a channel or a chat in the
    /// selected room's stack, never as a destination of its own.
    func open(sidebarRow row: SidebarModel.Row) {
        switch row.kind {
        case .channel(let id, let login, let name):
            Haptics.selection()
            openChannel(id: id, login: login, name: name)
        case .chat(let id, let login, let name):
            Haptics.selection()
            ChatsModel.shared.open(ChatsModel.Entry(id: id, login: login, name: name))
            select(.chats)
        }
    }

    /// Whether the rooms stand at the top of the window, over the page in front, where a push does not take them away. An
    /// iPad puts them there in every window that is not as narrow as a phone, however low it is.
    var roomsStandOnTop: Bool {
        usesSidebar || traitCollection.userInterfaceIdiom == .pad && traitCollection.horizontalSizeClass == .regular
    }

    /// Puts every room and its count in their own place on a bar that stands at the window's side, as an iPhone Duo's
    /// does. UIKit leaves the button of a room that stays where it stood when as many rooms come as go, so signing in
    /// drew Clips over Top and the heart over the star. Where the bar has shrunk to the one button of the room in front,
    /// that button keeps the room before when Embr itself changes rooms, and a count that comes then, or the change
    /// between one button and all of them, leaves the count beside another room. Taken away and put back within one
    /// pass, the bar lays its buttons out again, and the counts are written anew because only one that comes after that
    /// finds its place. A page that hides the bar keeps it hidden.
    func layOutColumn() {
        guard !isTabBarHidden, VerticalBar.isPresent(in: selectedViewController?.traitCollection ?? traitCollection),
              selectedNavigationController?.viewControllers.contains(where: \.hidesBottomBarWhenPushed) != true else { return }
        setTabBarHidden(true, animated: false)
        view.layoutIfNeeded()
        setTabBarHidden(false, animated: false)
        for tab in tabs {
            guard let count = tab.badgeValue else { continue }
            tab.badgeValue = nil
            tab.badgeValue = count
        }
    }

    /// A picture in front has the whole of a window that grew until the rooms stand on top, as if it had opened there.
    func giveWindowToPicture() {
        guard (selectedNavigationController?.topViewController as? WindowTaking)?.takesWindow == true else { return }
        beginPlayback()
    }

    /// Hides the navigation chrome while the Clips room plays its tape: a sidebar gives its room back to the
    /// player, while every other phone-shaped window keeps the room's existing bar and turns the tape sideways.
    func setClipsRoomBarHidden(_ hidden: Bool, animated: Bool) {
        if usesSidebar {
            if hidden {
                beginPlayback()
            } else {
                endPlayback()
            }
            return
        }
        guard OrientationCoordinator.isPhone,
              !OrientationCoordinator.usesTabletLayout(for: view.bounds.size) else { return }
        setTabBarHidden(hidden, animated: animated)
    }
}
