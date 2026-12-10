import UIKit
import Combine
import EmbrCore

@MainActor
final class RootTabBarController: UITabBarController {
    private let auth: AuthService
    private let settings: SettingsStore
    private var cancellables = Set<AnyCancellable>()
    var isLoggedIn = false
    private var hasBuiltTabs = false
    private var hasChosenInitialTab = false
    private var hasUserSelectedTab = false
    let clipGate = ClipModeTransition()
    var clipsReturnMask: UIInterfaceOrientationMask?

    enum Tab: String, CaseIterable {
        case clips
        case following
        case favorites
        case top
        case chats
        case search
        case settings
    }

    lazy var clipsNav = wrap(ClipsViewController())
    lazy var topNav = wrap(TopViewController())
    lazy var favoritesNav = wrap(FavoritesViewController())
    lazy var chatsNav = wrap(ChatsViewController())
    lazy var searchNav = wrap(SearchViewController())
    private lazy var settingsNav = wrap(SettingsViewController())
    var followingNav: UINavigationController?

    private lazy var clipsTab = makeTab(.clips, navigation: clipsNav)
    private lazy var topTab = makeTab(.top, navigation: topNav)
    private lazy var favoritesTab = makeTab(.favorites, navigation: favoritesNav)
    private lazy var chatsTab = makeTab(.chats, navigation: chatsNav)
    private lazy var searchTab: UITab = {
        let navigation = searchNav
        return UISearchTab { _ in navigation }
    }()
    private lazy var settingsTab = makeTab(.settings, navigation: settingsNav)
    private var followingTab: UITab?

    private let liveSidebar = LiveSidebarModel()
    private lazy var liveGroup: UITabGroup = {
        let group = UITabGroup(
            title: EmbrSidebarOutline.liveTitle,
            image: UIImage(systemName: EmbrSidebarOutline.liveSymbol),
            identifier: EmbrSidebarOutline.Identifier.live,
            children: []
        ) { _ in Self.placeholder() }
        group.preferredPlacement = .sidebarOnly
        group.sidebarAppearance = .rootSection
        group.isHidden = true
        return group
    }()

    /// The sections under Live Now: what is on screen, the chats kept open, the favorites that are
    /// offline and what was watched last. Each one is a root section of the same sidebar, so a
    /// tablet window's rail reads like a library rather than a list of live channels alone.
    private let sidebarSections = SidebarModel()
    private var sectionGroups: [SidebarModel.Section: UITabGroup] = [:]
    private var authUser: AuthenticatedUser?

    /// The Midgar sidebar a window without the system's sidebar has instead: every phone, and an iPad window too
    /// narrow for the rail.
    private lazy var phoneSidebar = EmbrPhoneSidebar(root: self)

    /// The live-channel sidebar and the tabs beside it, for a window with room for both: every
    /// iPad window and a foldable's inner display held wide. Read from the window's size on every
    /// layout pass, so folding the device moves the app between the phone's tabs and the tablet's
    /// rooms without a relaunch.
    private var usesSidebar = false

    /// A tablet-shaped window shows every room as a tab, including Settings: there is no five-tab
    /// limit on a vertical bar, and Settings as a sheet would hang over the fold.
    var settingsIsTab = false

    private var sidebarLeftInset: CGFloat = 0
    private var sidebarRightInset: CGFloat = 0

    private lazy var floatingPlayer = FloatingPlayerController()
    private var floatingBottom: NSLayoutConstraint?

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        OrientationCoordinator.mask
    }

    #if DEBUG
    override var prefersStatusBarHidden: Bool {
        ScreenshotHarness.hidesStatusBar || super.prefersStatusBarHidden
    }

    override var childForStatusBarHidden: UIViewController? {
        ScreenshotHarness.hidesStatusBar ? nil : super.childForStatusBarHidden
    }
    #endif

    init(auth: AuthService = AuthService.shared, settings: SettingsStore = .shared) {
        self.auth = auth
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        applyBarAppearance()
        phoneSidebar.install(changes: sidebarChanges)
        applyWindowShape(force: true)
        setUpFloatingPlayer()
        rebuildTabs()
        bind()
        FollowedLiveService.shared.start(tabBar: self)
        FavoritesLiveMonitor.shared.start()
        liveSidebar.start()
        sidebarSections.start()
        updateSidebarHeader()
        updateSidebarFooter()
        VerticalBar.observe(self) { controller in
            controller.applyWindowShape(force: true)
            controller.updateLiveRefresh()
        }
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (controller: RootTabBarController, _) in
            controller.updateLiveRefresh()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyWindowShape(force: false)
        applySidebarInsets()
        dockFloatingPlayer()
        view.bringSubviewToFront(floatingPlayer.view)
    }

    /// The floating bar clears the tab bar when it lies across the bottom of the window, and the
    /// home indicator when the window keeps its rooms at the top or down a side edge instead. The
    /// bar's height is added to the safe area by hand, because a tablet's tab bar is not always in
    /// this controller's own hierarchy to constrain against.
    private func dockFloatingPlayer() {
        var overlap: CGFloat = 0
        if !VerticalBar.isPresent(in: traitCollection), !tabBar.isHidden, tabBar.isDescendant(of: view) {
            let frame = tabBar.frame
            if frame.width > view.bounds.width / 2, frame.minY > view.bounds.height / 2 {
                overlap = max(0, view.bounds.height - frame.minY)
            }
        }
        let inset = -(10 + overlap)
        guard let floatingBottom, abs(floatingBottom.constant - inset) > 0.5 else { return }
        floatingBottom.constant = inset
    }

    /// The bar that keeps a stream playing after its page is gone sits just above the tab bar,
    /// never wider than a comfortable reading measure, so it reads the same on a phone, on a
    /// folded-open Duo and on an iPad.
    private func setUpFloatingPlayer() {
        addChild(floatingPlayer)
        floatingPlayer.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(floatingPlayer.view)
        let fullWidth = floatingPlayer.view.widthAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.widthAnchor,
            constant: -24
        )
        fullWidth.priority = .defaultHigh
        let bottom = floatingPlayer.view.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor,
            constant: -10
        )
        floatingBottom = bottom
        NSLayoutConstraint.activate([
            bottom,
            floatingPlayer.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            floatingPlayer.view.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            floatingPlayer.view.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            fullWidth,
            floatingPlayer.view.heightAnchor.constraint(equalToConstant: 60)
        ])
        floatingPlayer.didMove(toParent: self)
        floatingPlayer.onExpand = { [weak self] in
            self?.openFloatingChannel()
        }
    }

    /// Reopens the channel the floating bar is playing in the room the viewer is in now, so going
    /// back from it lands where they were browsing rather than on the tab the stream started in.
    private func openFloatingChannel() {
        guard let session = PlaybackSession.shared.channel, let navigation = selectedNavigationController else { return }
        if let current = navigation.topViewController as? ChannelViewController,
           current.broadcasterID == session.id {
            return
        }
        navigation.pushViewController(ChannelViewController(channel: session.info), animated: true)
    }

    #if DEBUG
    func reopenFloatingChannelForScreenshot() {
        openFloatingChannel()
    }
    #endif

    /// A tablet's sidebar is drawn over the selected room instead of narrowing it, so each room is
    /// told how much of its window the rail has taken and lays its content out beside it. Without
    /// this a foldable's inner display or an iPad shows its first columns underneath the rail.
    private func applySidebarInsets() {
        guard #available(iOS 26.0, *) else { return }
        let guide = contentLayoutGuide.layoutFrame
        let left: CGFloat
        let right: CGFloat
        if usesSidebar, !sidebar.isHidden, guide.width > 0 {
            left = max(0, guide.minX)
            right = max(0, view.bounds.width - guide.maxX)
        } else {
            left = 0
            right = 0
        }
        guard abs(left - sidebarLeftInset) > 0.5 || abs(right - sidebarRightInset) > 0.5 else { return }
        sidebarLeftInset = left
        sidebarRightInset = right
        let insets = UIEdgeInsets(top: 0, left: left, bottom: 0, right: right)
        for controller in viewControllers ?? [] {
            controller.additionalSafeAreaInsets = insets
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateLiveRefresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.phoneSidebar.warm()
            (self?.clipsNav.viewControllers.first as? ClipsViewController)?.prewarm()
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.clipGate.rotationDidSettle()
        }
    }

    /// Moves the window between the phone's five-tab bar and the tablet's rooms and live sidebar
    /// when folding, turning or resizing changes how much room there is.
    private func applyWindowShape(force: Bool) {
        let room = OrientationCoordinator.hasRoomForSidebar(in: view.bounds.size)
        let rooms = OrientationCoordinator.usesTabletLayout(for: view.bounds.size)
        let vertical = VerticalBar.isPresent(in: traitCollection)
        let layout: UITabBarController.Sidebar.Layout = rooms ? .tile : .overlap
        if sidebar.preferredLayout != layout { sidebar.preferredLayout = layout }
        let wantedMode: UITabBarController.Mode = room ? .tabSidebar : .tabBar
        if mode != wantedMode { mode = wantedMode }
        var sidebar = room
        if #available(iOS 27.0, *) {
            sidebar = room && self.sidebar.isAvailable
        }
        let settingsAsTab = sidebar || (rooms && vertical)
        guard force || sidebar != usesSidebar || settingsAsTab != settingsIsTab else { return }
        let first = !hasBuiltTabs
        let current = selectedTab.flatMap(tab(of:))
        usesSidebar = sidebar
        settingsIsTab = settingsAsTab
        if sidebar {
            self.sidebar.delegate = self
        }
        updateSettingsButtons()
        rebuildTabs()
        if let current, let restored = uiTab(for: current), tabs.contains(where: { $0 === restored }) {
            selectedTab = restored
        }
        if settingsIsTab, settingsNav.presentingViewController != nil {
            settingsNav.dismiss(animated: false)
            select(.settings)
        }
        if !first { updateLiveRefresh() }
    }

    /// Which room a tab stands for, so a window that changes shape can stay in it.
    private func tab(of tab: UITab) -> Tab? {
        Tab.allCases.first { uiTab(for: $0) === tab }
    }

    /// The gear that opens Settings on a phone, where Settings is not a tab. A tablet window shows
    /// Settings in the bar instead, so the gear goes away there and comes back when it folds down.
    func setFollowingBadge(_ count: Int) {
        followingTab?.badgeValue = count > 0 ? "\(count)" : nil
    }

    func select(_ tab: Tab) {
        phoneSidebar.leave()
        if tab == .settings, !settingsIsTab {
            presentSettings()
            return
        }
        guard let target = uiTab(for: tab), tabs.contains(where: { $0 === target }) else { return }
        guard target !== selectedTab else { return }
        hasUserSelectedTab = true
        if tab == .clips {
            enterClipsRoom(target)
            return
        }
        if selectedRoom == .clips {
            leaveClipsRoom(to: target)
            return
        }
        commitRoom(target)
    }

    func commitRoom(_ target: UITab) {
        closePlayback(in: selectedNavigationController)
        selectedTab = target
    }

    /// Leaving a tab while a channel or video plays in it closes that page, so its stream does
    /// not go on playing out of sight and the tab bar it hid comes back.
    func closePlayback(in navigation: UINavigationController?) {
        guard let navigation, navigation.viewControllers.contains(where: { $0 is PlaybackPage }) else { return }
        navigation.popToRootViewController(animated: false)
    }

    /// The room the viewer was in before this one, so the Clips room can hand the window back
    /// when its own tab bar is hidden behind the tape.
    var lastRoom: Tab?
    private var hidesChromeForPlayback = false
    private var restoresSidebar = false

    /// A playing video wants the whole window, so on iPad the floating tab bar and an open
    /// sidebar step aside while a channel or video is on screen and return when the viewer goes
    /// back to browsing. The phone's tab bar is already hidden by the push. UIKit is sensitive
    /// to the order: hiding the sidebar before the tab bar leaves a phantom bottom bar in the
    /// safe area, and showing the tab bar before the sidebar leaves the sidebar's inset behind.
    func beginPlayback(keepsRails: Bool = false) {
        guard usesSidebar, !hidesChromeForPlayback, !keepsRails else { return }
        hidesChromeForPlayback = true
        restoresSidebar = !sidebar.isHidden
        setTabBarHidden(true, animated: false)
        sidebar.isHidden = true
    }

    func endPlayback() {
        guard hidesChromeForPlayback else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.hidesChromeForPlayback,
                  !(self.selectedNavigationController?.topViewController is PlaybackPage) else { return }
            self.hidesChromeForPlayback = false
            if self.restoresSidebar { self.sidebar.isHidden = false }
            self.setTabBarHidden(false, animated: false)
        }
    }

    var selectedNavigationController: UINavigationController? {
        selectedViewController as? UINavigationController
    }

    /// The tabs in the order they are shown, which the Go menu numbers.
    var orderedTabs: [Tab] {
        let shown = tabs.compactMap { shown in Tab.allCases.first { uiTab(for: $0) === shown } }
        return settingsIsTab ? shown : shown + [.settings]
    }

    /// Whether a Go-menu command or keyboard shortcut has a tab to land on right now.
    func canSelect(_ tab: Tab) -> Bool {
        if tab == .settings { return true }
        guard let target = uiTab(for: tab) else { return false }
        return tabs.contains { $0 === target }
    }

    private func uiTab(for tab: Tab) -> UITab? {
        switch tab {
        case .clips: return clipsTab
        case .following: return followingTab
        case .favorites: return favoritesTab
        case .top: return topTab
        case .chats: return chatsTab
        case .search: return searchTab
        case .settings: return settingsTab
        }
    }

    private func setFavoritesBadge(_ count: Int) {
        favoritesTab.badgeValue = count > 0 ? "\(count)" : nil
    }

    private func setChatsBadge(_ count: Int) {
        chatsTab.badgeValue = count > 0 ? "\(count)" : nil
    }

    private func bind() {
        auth.statePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated {
                    self?.handle(state)
                    self?.updateSidebarHeader()
                }
            }
            .store(in: &cancellables)
        FavoritesLiveMonitor.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    self?.setFavoritesBadge(FavoritesLiveMonitor.shared.liveCount)
                    self?.updateSidebarFooter()
                }
            }
            .store(in: &cancellables)
        ChatsModel.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    self?.setChatsBadge(ChatsModel.shared.unseenMentions)
                    self?.updateChatsSidebar()
                }
            }
            .store(in: &cancellables)
        liveSidebar.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.updateLiveGroup(self.liveSidebar.entries)
                    self.updateSidebarFooter()
                }
            }
            .store(in: &cancellables)
        sidebarSections.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] groups in
                MainActor.assumeIsolated { self?.applySidebarSections(groups) }
            }
            .store(in: &cancellables)
    }

    private func handle(_ state: AuthState) {
        switch state {
        case .anonymous: authUser = nil
        case .authenticated(let user): authUser = user
        }
        let loggedIn: Bool
        switch state {
        case .anonymous: loggedIn = false
        case .authenticated: loggedIn = true
        }
        guard loggedIn != isLoggedIn || !hasBuiltTabs else { return }
        isLoggedIn = loggedIn
        rebuildTabs()
        if loggedIn {
            FollowedLiveService.shared.refreshForced()
        } else {
            FollowedLiveService.shared.reset()
        }
    }

    /// Shows the rooms for who is signed in and the window's shape, keeping the room in front, or the preferred
    /// start room until the viewer picks one, and gives each room's first screen the phone sidebar's button.
    private func rebuildTabs() {
        hasBuiltTabs = true
        let tabs = assembledTabs()
        let previous = selectedTab
        setTabs(tabs, animated: false)
        UIMenuSystem.main.setNeedsRebuild()
        if !hasChosenInitialTab {
            hasChosenInitialTab = true
            selectedTab = preferredStartTab ?? previous ?? tabs.first
        } else if !hasUserSelectedTab, let preferred = preferredStartTab {
            selectedTab = preferred
        } else if let previous, tabs.contains(where: { $0 === previous }) {
            selectedTab = previous
        }
        phoneSidebar.roomsChanged(roomStacks)
    }

    /// The rooms in `EmbrSidebarOutline`'s order, Settings among them only where it is a tab, then the sidebar's
    /// live channels and sections in a window that shows the system's sidebar.
    private func assembledTabs() -> [UITab] {
        if isLoggedIn {
            followingTab = followingTab ?? makeFollowingTab()
        } else {
            followingTab = nil
            followingNav = nil
        }
        let rooms = usesSidebar
            ? EmbrSidebarOutline.places(signedIn: isLoggedIn)
            : EmbrSidebarOutline.barPlaces(signedIn: isLoggedIn)
        var tabs = rooms
            .filter { $0 != .settings || settingsIsTab }
            .compactMap(uiTab(for:))
        if usesSidebar {
            tabs.append(liveGroup)
            tabs.append(contentsOf: EmbrSidebarOutline.sections.map(sidebarGroup(for:)))
        }
        return tabs
    }

    /// The navigation stack of every room on the phone's tab bar.
    private var roomStacks: [UINavigationController] {
        [clipsNav, followingNav, favoritesNav, topNav, chatsNav, searchNav].compactMap { $0 }
    }

    private var preferredStartTab: UITab? {
        switch settings.current.startTabPreference {
        case .following:
            return isLoggedIn ? (followingTab ?? favoritesTab) : topTab
        case .favorites:
            return favoritesTab
        case .top:
            return topTab
        }
    }

    private func makeFollowingTab() -> UITab {
        let navigation = wrap(FollowingViewController())
        followingNav = navigation
        return makeTab(.following, navigation: navigation)
    }

    private func makeTab(_ tab: Tab, navigation: UINavigationController) -> UITab {
        let image = UIImage(systemName: EmbrSidebarOutline.symbol(of: tab))
        let uiTab = UITab(title: EmbrSidebarOutline.title(of: tab), image: image, identifier: tab.rawValue) { _ in navigation }
        uiTab.preferredPlacement = .fixed
        #if compiler(>=6.4)
        if #available(iOS 26.1, *) {
            uiTab.selectedImage = UIImage(systemName: EmbrSidebarOutline.selectedSymbol(of: tab))
        }
        #endif
        return uiTab
    }

    /// Settings' navigation stack, whether it is a tab or, on the phone, opened over the tabs.
    var settingsNavigationController: UINavigationController { settingsNav }

    /// Opens Settings over the current tab, on the phone where it is not a tab. A vertical bar puts
    /// the done item at the top of its column and insets the page beside it, which a page sheet does
    /// not do, so there the page takes the whole window.
    func presentSettings() {
        phoneSidebar.leave()
        guard settingsNav.presentingViewController == nil else { return }
        settingsNav.popToRootViewController(animated: false)
        settingsNav.viewControllers.first?.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.settingsNav.dismiss(animated: true)
        })
        settingsNav.modalPresentationStyle = VerticalBar.isPresent(in: selectedViewController?.traitCollection ?? traitCollection)
            ? .fullScreen
            : .pageSheet
        (presentedViewController ?? self).present(settingsNav, animated: true)
    }

    private func searchButton() -> UIBarButtonItem {
        UIBarButtonItem(image: UIImage(systemName: "magnifyingglass"), primaryAction: UIAction(title: String(localized: "Search")) { [weak self] _ in
            self?.select(.search)
            (self?.searchNav.viewControllers.first as? SearchViewController)?.focusSearchField()
        })
    }

    func settingsButton() -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: "gearshape"), primaryAction: UIAction(title: String(localized: "Settings")) { [weak self] _ in
            self?.presentSettings()
        })
        item.accessibilityLabel = String(localized: "Settings")
        return item
    }

    private func wrap(_ controller: UIViewController) -> UINavigationController {
        if !settingsIsTab, !(controller is SettingsViewController) {
            controller.navigationItem.leftBarButtonItem = settingsButton()
        }
        let navigation = UINavigationController(rootViewController: controller)
        navigation.navigationBar.prefersLargeTitles = true
        navigation.navigationBar.tintColor = Theme.accent
        navigation.tabBarItem = controller.tabBarItem
        return navigation
    }

    private func applyBarAppearance() {
        tabBar.tintColor = Theme.accent
    }

    /// One sidebar row per live channel. Rows are reused by identifier so the sidebar keeps its
    /// scroll position and highlight while viewer counts change underneath: the children are only
    /// replaced when a channel joins or leaves, and otherwise each row is restyled in place.
    private func updateLiveGroup(_ entries: [LiveSidebarModel.Entry]) {
        let existing = Dictionary(liveGroup.children.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        let children = entries.map { entry -> UITab in
            let stream = entry.stream
            let identifier = EmbrSidebarOutline.liveID(stream)
            let tab = existing[identifier] ?? UITab(title: stream.userName, image: nil, identifier: identifier) { _ in Self.placeholder() }
            tab.title = stream.userName
            tab.subtitle = stream.gameName.isEmpty ? nil : stream.gameName
            tab.image = liveSidebar.avatars[stream.userID] ?? UIImage(systemName: "person.crop.circle.fill")
            tab.userInfo = entry
            tab.preferredPlacement = .sidebarOnly
            return tab
        }
        if liveGroup.children.map(\.identifier) != children.map(\.identifier) {
            liveGroup.children = children
        }
        liveGroup.isHidden = children.isEmpty
        for child in children { sidebar.reconfigureItem(for: child) }
    }

    /// The sidebar's own group for a section, created once and kept so its scroll position and
    /// expansion survive every rebuild of its rows.
    private func sidebarGroup(for section: SidebarModel.Section) -> UITabGroup {
        if let existing = sectionGroups[section] { return existing }
        let group = UITabGroup(
            title: "",
            image: nil,
            identifier: EmbrSidebarOutline.sectionID(section),
            children: []
        ) { _ in Self.placeholder() }
        group.preferredPlacement = .sidebarOnly
        group.sidebarAppearance = .rootSection
        group.isHidden = true
        sectionGroups[section] = group
        return group
    }

    private func applySidebarSections(_ groups: [SidebarModel.Group]) {
        for section in EmbrSidebarOutline.sections {
            let group = sidebarGroup(for: section)
            guard let model = groups.first(where: { $0.section == section }), !model.rows.isEmpty else {
                group.isHidden = true
                continue
            }
            let existing = Dictionary(group.children.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
            let children = model.rows.map { row -> UITab in
                let tab = existing[row.id] ?? UITab(
                    title: row.title,
                    image: UIImage(systemName: row.symbol),
                    identifier: row.id
                ) { _ in Self.placeholder() }
                tab.title = row.title
                tab.subtitle = row.subtitle
                tab.image = UIImage(systemName: row.symbol)
                tab.badgeValue = row.badge
                tab.userInfo = row
                tab.preferredPlacement = .sidebarOnly
                return tab
            }
            group.title = model.title
            if group.children.map(\.identifier) != children.map(\.identifier) {
                group.children = children
            }
            group.isHidden = false
            for child in children { sidebar.reconfigureItem(for: child) }
        }
    }

    /// The Chats section follows each open chat's unread count, which changes without the open
    /// chats themselves changing, so its rows are restyled rather than rebuilt.
    private func updateChatsSidebar() {
        guard let group = sectionGroups[.chats] else { return }
        for tab in group.children {
            guard case .chat(let id, _, _)? = (tab.userInfo as? SidebarModel.Row)?.kind,
                  let session = ChatsModel.shared.session(for: id) else { continue }
            let badge = session.unread > 0 ? "\(session.unread)" : nil
            guard tab.badgeValue != badge else { continue }
            tab.badgeValue = badge
            sidebar.reconfigureItem(for: tab)
        }
    }

    /// Who is browsing, at the top of the rail, so the sidebar is a place and not only a list.
    private func updateSidebarHeader() {
        var content = UIListContentConfiguration.subtitleCell()
        content.text = EmbrSidebarOutline.accountName(authUser)
        content.secondaryText = EmbrSidebarOutline.accountLine(authUser)
        content.image = UIImage(systemName: authUser == nil ? "person.crop.circle" : "person.crop.circle.fill")
        content.imageProperties.maximumSize = CGSize(width: 36, height: 36)
        content.textProperties.font = .preferredFont(forTextStyle: .headline)
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.secondaryTextProperties.color = Theme.secondaryText
        sidebar.headerContentConfiguration = content
    }

    private func updateSidebarFooter() {
        var content = UIListContentConfiguration.cell()
        content.text = EmbrSidebarOutline.liveLine(liveSidebar.entries.count)
        content.textProperties.font = .preferredFont(forTextStyle: .footnote)
        content.textProperties.color = Theme.secondaryText
        sidebar.footerContentConfiguration = content
    }

    /// Live rows open their channel in the current tab and are never selected themselves, so
    /// the view controller UIKit requires of every tab is never shown; it matches the
    /// background in case it ever flashes.
    private static func placeholder() -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = Theme.background
        return controller
    }

    private func updateLiveRefresh() {
        guard usesSidebar else {
            liveSidebar.setVisible(false)
            return
        }
        let visible = traitCollection.horizontalSizeClass == .regular && !sidebar.isHidden
        liveSidebar.setVisible(visible)
        updateSidebarFooter()
    }

    /// A sidebar channel opens on top of whatever tab is showing, replacing a channel already
    /// open there rather than stacking one channel on another.
    private func openLiveChannel(_ entry: LiveSidebarModel.Entry) {
        let stream = entry.stream
        openChannel(id: stream.userID, login: stream.userLogin, name: stream.userName)
    }

    func openChannel(id: String, login: String, name: String) {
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
            navigation.setViewControllers(stack, animated: true)
            return
        }
        navigation.pushViewController(ChannelViewController(channel: channel), animated: true)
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
}

extension RootTabBarController: UITabBarControllerDelegate {
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        if let entry = tab.userInfo as? LiveSidebarModel.Entry {
            Haptics.selection()
            openLiveChannel(entry)
            return false
        }
        if let row = tab.userInfo as? SidebarModel.Row {
            open(sidebarRow: row)
            return false
        }
        hasUserSelectedTab = true
        if tab === selectedTab {
            scrollActiveToTop(tab.viewController)
            return true
        }
        if let target = self.tab(of: tab) {
            if target == .clips {
                enterClipsRoom(tab)
                return false
            }
            if selectedRoom == .clips {
                leaveClipsRoom(to: tab)
                return false
            }
        }
        closePlayback(in: selectedNavigationController)
        return true
    }

    /// Reached only if UIKit selects a sidebar row without first asking `shouldSelectTab`: the
    /// previous tab comes back and the row opens in it all the same.
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        guard !clipGate.isRunning else { return }
        if let previous = previousTab.flatMap(tab(of:)), previous != .clips {
            lastRoom = previous
        }
        let restore = previousTab.flatMap { candidate in
            tabs.contains(where: { $0 === candidate }) ? candidate : self.selectedTab
        }
        if let entry = selectedTab.userInfo as? LiveSidebarModel.Entry {
            self.selectedTab = restore ?? tabs.first
            openLiveChannel(entry)
            return
        }
        if let row = selectedTab.userInfo as? SidebarModel.Row {
            self.selectedTab = restore ?? tabs.first
            open(sidebarRow: row)
        }
    }

    private func scrollActiveToTop(_ viewController: UIViewController?) {
        let root = (viewController as? UINavigationController)?.viewControllers.first ?? viewController
        guard let scrollable = root as? ScrollsToTop else { return }
        Haptics.selection()
        scrollable.scrollToTop()
    }
}

extension RootTabBarController: UITabBarController.Sidebar.Delegate {
    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebarAvailabilityDidChange sidebar: UITabBarController.Sidebar
    ) {
        applyWindowShape(force: true)
        updateLiveRefresh()
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebarVisibilityWillChange sidebar: UITabBarController.Sidebar,
        animator: any UITabBarController.Sidebar.Animating
    ) {
        animator.addCompletion { [weak self] in
            self?.updateLiveRefresh()
        }
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        itemFor request: UITabSidebarItem.Request
    ) -> UITabSidebarItem {
        let item = UITabSidebarItem(request: request)
        styleSidebarItem(item)
        return item
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        update item: UITabSidebarItem
    ) {
        styleSidebarItem(item)
    }

    /// A live channel row: a round avatar, the category beneath the name, and a red dot with the
    /// viewer count at the trailing edge. The sidebar's other rows are a symbol, the channel's
    /// login and the chat's unread count, and the channel on screen wears a waveform.
    private func styleSidebarItem(_ item: UITabSidebarItem) {
        guard case .tab(let tab) = item.content else { return }
        if let entry = tab.userInfo as? LiveSidebarModel.Entry {
            var content = item.defaultContentConfiguration()
            content.imageProperties.maximumSize = CGSize(width: 28, height: 28)
            content.imageProperties.reservedLayoutSize = CGSize(width: 28, height: 28)
            content.imageProperties.cornerRadius = 14
            content.secondaryTextProperties.color = Theme.secondaryText
            content.secondaryTextProperties.numberOfLines = 1
            item.contentConfiguration = content
            item.accessories = [.customView(configuration: .init(
                customView: LiveViewerCountView(count: entry.stream.viewerCount),
                placement: .trailing(),
                reservedLayoutWidth: .actual,
                tintColor: Theme.secondaryText,
                maintainsFixedSize: false
            ))]
            return
        }
        guard let row = tab.userInfo as? SidebarModel.Row else { return }
        var content = item.defaultContentConfiguration()
        content.imageProperties.maximumSize = CGSize(width: 24, height: 24)
        content.imageProperties.reservedLayoutSize = CGSize(width: 24, height: 24)
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.numberOfLines = 1
        if row.alerts { content.textProperties.color = Theme.accent }
        item.contentConfiguration = content
        if row.badge == nil {
            item.accessories = []
        }
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        contextMenuConfigurationFor tab: UITab
    ) -> UIContextMenuConfiguration? {
        guard let host = selectedNavigationController?.topViewController else { return nil }
        if let entry = tab.userInfo as? LiveSidebarModel.Entry {
            let stream = entry.stream
            return ChannelActions.configuration(login: stream.userLogin, broadcasterID: stream.userID, name: stream.userName, from: host)
        }
        switch (tab.userInfo as? SidebarModel.Row)?.kind {
        case .channel(let id, let login, let name):
            return ChannelActions.configuration(login: login, broadcasterID: id, name: name, from: host)
        case .chat(let id, _, _):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(children: [
                    UIAction(title: String(localized: "Close Chat"), image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in
                        ChatsModel.shared.close(id)
                    }
                ])
            }
        case nil:
            return nil
        }
    }

    /// Star or unstar a channel, close a chat, or forget a recently watched channel, from the row
    /// itself rather than from the page it opens.
    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        leadingSwipeActionsConfigurationFor tab: UITab
    ) -> UISwipeActionsConfiguration? {
        guard case .channel(let id, let login, let name)? = (tab.userInfo as? SidebarModel.Row)?.kind else { return nil }
        let isFavorite = FavoritesStore.shared.isFavorite(id)
        let action = UIContextualAction(
            style: .normal,
            title: isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite")
        ) { _, _, completion in
            FavoritesStore.shared.toggle(id: id, login: login, name: name)
            Haptics.notify(.success)
            completion(true)
        }
        action.image = UIImage(systemName: isFavorite ? "star.slash" : "star")
        action.backgroundColor = Theme.accent
        return UISwipeActionsConfiguration(actions: [action])
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        trailingSwipeActionsConfigurationFor tab: UITab
    ) -> UISwipeActionsConfiguration? {
        guard let row = tab.userInfo as? SidebarModel.Row else { return nil }
        switch row.kind {
        case .chat(let id, _, _):
            let close = UIContextualAction(style: .destructive, title: String(localized: "Close")) { _, _, completion in
                ChatsModel.shared.close(id)
                completion(true)
            }
            close.image = UIImage(systemName: "xmark")
            return UISwipeActionsConfiguration(actions: [close])
        case .channel(let id, _, _) where row.id.hasPrefix("recent."):
            let remove = UIContextualAction(style: .destructive, title: String(localized: "Remove")) { _, _, completion in
                WatchHistoryStore.shared.remove(id: id)
                completion(true)
            }
            remove.image = UIImage(systemName: "clock.badge.xmark")
            return UISwipeActionsConfiguration(actions: [remove])
        case .channel:
            return nil
        }
    }
}

/// A red live dot and the viewer count, trailing a sidebar channel row.
@MainActor
extension RootTabBarController {
    /// Whether this window shows the system's sidebar, which the Midgar sidebar then yields to.
    var showsTabletSidebar: Bool { usesSidebar }

    /// The room in front.
    var selectedRoom: Tab? { selectedTab.flatMap(tab(of:)) }

    /// What the iPhone's sidebar lists, read from the models the iPad's sidebar shows and the badges on its tabs.
    var sidebarFacts: EmbrSidebarOutline.Facts {
        EmbrSidebarOutline.Facts(
            user: isLoggedIn ? authUser : nil,
            badges: Tab.allCases.reduce(into: [Tab: String]()) { badges, tab in badges[tab] = uiTab(for: tab)?.badgeValue },
            live: liveSidebar.entries,
            avatars: Set(liveSidebar.avatars.keys),
            groups: sidebarSections.groups,
            isMember: SupporterStore.shared.isSupporter
        )
    }

    /// Every change to what the sidebars list: the live channels, the sections, the chats' badges, the favorites'
    /// and the follows' live counts, and who is signed in.
    private var sidebarChanges: AnyPublisher<Void, Never> {
        Publishers.MergeMany(
            liveSidebar.changes.eraseToAnyPublisher(),
            sidebarSections.changes.map { _ in () }.eraseToAnyPublisher(),
            ChatsModel.shared.changes.eraseToAnyPublisher(),
            FavoritesLiveMonitor.shared.changes.eraseToAnyPublisher(),
            FollowedLiveService.shared.changes.eraseToAnyPublisher(),
            auth.statePublisher.map { _ in () }.eraseToAnyPublisher()
        )
        .eraseToAnyPublisher()
    }

    /// A live channel's round avatar, once it has loaded.
    func liveAvatar(_ userID: String) -> UIImage? {
        liveSidebar.avatars[userID]
    }

    /// The ids the system's sidebar lists for `tabs`, top to bottom: each room as its `Tab`, then the rows of every
    /// group that shows.
    private func listedIDs(of tabs: [UITab]) -> [String] {
        tabs.flatMap { shown -> [String] in
            guard let group = shown as? UITabGroup else { return [tab(of: shown)?.rawValue ?? shown.identifier] }
            return group.isHidden ? [] : group.children.map(\.identifier)
        }
    }

    #if DEBUG
    /// What the system's sidebar lists for `signedIn`, `live` and `groups`, laid out as a tablet window lays it out
    /// but without loading the window: what a test holds the iPhone's sidebar to.
    func tabletSidebarIDs(signedIn: Bool, live: [LiveSidebarModel.Entry], groups: [SidebarModel.Group]) -> [String] {
        isLoggedIn = signedIn
        usesSidebar = true
        settingsIsTab = true
        updateLiveGroup(live)
        applySidebarSections(groups)
        return listedIDs(of: assembledTabs())
    }
    #endif
}
