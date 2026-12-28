#if DEBUG
import UIKit
import EmbrCore
import MidgarCore
import MidgarKit

/// Drives the app straight to a screen for App Store and Duo screenshot capture. Every option is
/// read from a launch argument (`-screenshotRoute channel`) or, for tools that can only set the
/// environment, from `SHOT_ROUTE=channel`. DEBUG-only; never compiled into a Release build.
@MainActor
enum ScreenshotRouter {
    private static let completedOnboardingKey = "completedOnboarding"
    /// How long the `offer` route waits before the sheet comes up, so the work of launching is over and a frame watch
    /// measures the sheet alone.
    private static let offerDelay: TimeInterval = 3

    /// Picks a look to try in chat before the route opens: `wear` (Midnight, a glowing rose name, Rounded) or `spent`.
    /// Closes every stream window, open or kept for restoring, so a device a check opened one on is left as it was.
    private static func closeStreamWindows() {
        for session in UIApplication.shared.openSessions where session.configuration.delegateClass == StreamSceneDelegate.self
            || StreamWindow.channel(from: session.stateRestorationActivity) != nil {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil)
        }
    }

    /// Opens a channel in a stream window three seconds in, beside the main window, as dragging it out would.
    private static func openStreamWindow(_ login: String, beside tabBar: RootTabBarController) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak tabBar] in
            let name = DemoWorld.channel(login: login)?.name ?? login
            let id = DemoWorld.channel(login: login)?.id ?? option("StreamWindowID") ?? login
            StreamWindow.open(id: id, login: login, name: name, from: tabBar?.view.window?.windowScene)
        }
    }

    private static func poseLookTaste(_ pose: String) {
        guard pose != "spent" else {
            LookTasteStore.shared.poseForScreenshots(spent: true)
            return
        }
        LookTasteStore.shared.poseForScreenshots(spent: false)
        var look = SupporterLookChoice.tryOn
        look.theme = .midnight
        look.accent = .rose
        look.badgeColor = .rose
        look.nameStyle = .glow
        look.chatFont = .rounded
        LookTasteStore.shared.choose(look)
    }

    static func option(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-screenshot" + name), index + 1 < args.count {
            return args[index + 1]
        }
        return ProcessInfo.processInfo.environment["SHOT_" + name.uppercased()]
    }

    /// Returns whether a route was found. `onboarding` is found but left to the scene delegate,
    /// which presents the real first-run screen when the completed flag is clear.
    static func handle(_ tabBar: RootTabBarController, deepLinks: DeepLinkRouter) -> Bool {
        guard let route = option("Route") else { return false }
        UserDefaults.standard.set(route != "onboarding", forKey: completedOnboardingKey)
        ScreenshotHarness.isPosing = true
        applyAppearance()
        if DemoWorld.isActive { seedDemoState() }
        if option("ShowClipsTab") == "0" { SettingsStore.shared.update { $0.showClipsTab = false } }
        if let translate = option("TranslateChat") { SettingsStore.shared.update { $0.translateChat = translate == "1" } }
        if option("Sidebar") == "shown" { tabBar.sidebar.isHidden = false }
        if option("FrameWatch") != nil { MidgarFrameWatch.shared.start() }
        if option("Places") == "1" { ScreenshotPlaces.start() }
        if let login = option("StreamWindow") { openStreamWindow(login, beside: tabBar) }
        if option("CloseStreamWindows") == "1" { closeStreamWindows() }
        if let seconds = option("PopAfter").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak tabBar] in
                MidgarFrameWatch.shared.report("until leaving the page")
                tabBar?.selectedNavigationController?.popToRootViewController(animated: true)
            }
        }
        if let seconds = option("SnapshotAt").flatMap(Double.init) {
            after(seconds) { snapshotWindow(of: tabBar, named: option("SnapshotName") ?? route) }
        }
        ScreenshotHarness.searchQuery = option("Query")
        if let recents = option("Recents") {
            for query in recents.split(separator: ",").reversed() { RecentSearches().record(String(query)) }
        }
        ScreenshotHarness.moderates = option("Moderator") == "1"
        ScreenshotHarness.hidesStatusBar = option("StatusBar") == "hidden"
        tabBar.setNeedsStatusBarAppearanceUpdate()
        ScreenshotHarness.skippedLogins = Set(option("Skip")?.lowercased().split(separator: ",").map(String.init) ?? [])
        if route == "onboarding" { return false }
        if route == "walk" {
            ScreenshotWalk.start(on: tabBar, deepLinks: deepLinks)
            return true
        }
        if let look = option("LookTaste") { poseLookTaste(look) }
        let wantsSession = option("Auth") == "1" || option("LookTaste") != nil || route == "following" || route == "clipsgate"
        Task { @MainActor in
            if wantsSession, DemoWorld.isActive {
                await AuthService.shared.seedScreenshotAuth()
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
            perform(route, on: tabBar, deepLinks: deepLinks)
        }
        return true
    }

    /// Takes the floating player through its sizes, a step every `-screenshotFloatStep` seconds from two seconds after it
    /// came: `-screenshotFloat fold,open,close,scroll,chatting,reopen,back` or a room's name.
    private static func poseFloatingPlayer(on tabBar: RootTabBarController, after start: TimeInterval) {
        let step = option("FloatStep").flatMap(Double.init) ?? 1.5
        for (index, pose) in (option("Float") ?? "").split(separator: ",").enumerated() {
            after(start + 2 + step * Double(index)) {
                switch pose {
                case "fold": tabBar.floatingPlayer.setFolded(true)
                case "open": tabBar.floatingPlayer.setFolded(false)
                case "close": PlaybackSession.shared.stop()
                case "scroll": scrollRoomToEnd(of: tabBar)
                case "chatting":
                    ChatsModel.shared.seedForScreenshots(["paperlantern", "kitsunetea"].compactMap { login in
                        DemoWorld.channel(login: login).map { ChatsModel.Entry(id: $0.id, login: $0.login, name: $0.name) }
                    })
                    tabBar.select(.chats)
                case "reopen": tabBar.openFloatingChannel()
                case "back": tabBar.selectedNavigationController?.popToRootViewController(animated: true)
                default: RootTabBarController.Tab(rawValue: String(pose)).map(tabBar.select)
                }
                after(step - 0.4) { logFloat(pose: String(pose), on: tabBar) }
            }
        }
    }

    private static func logFloat(pose: String, on tabBar: RootTabBarController) {
        let room = tabBar.selectedNavigationController, player = tabBar.floatingPlayer.view.frame.integral
        let facts = "player \(player), covers \(Int(tabBar.floatingPlayer.covers)), room adds \(Int(room?.additionalSafeAreaInsets.bottom ?? 0)), \(PlaybackSession.shared.isRunning ? "playing" : "nothing playing")"
        MidgarLog.info("float check: \(pose), \(facts)", category: .ui)
    }

    private static func scrollRoomToEnd(of tabBar: RootTabBarController) {
        var views: [UIView] = [tabBar.selectedNavigationController?.topViewController?.view].compactMap { $0 }
        while let view = views.popLast() {
            guard let list = view as? UIScrollView, list.contentSize.height > list.bounds.height else {
                views.append(contentsOf: view.subviews)
                continue
            }
            return list.setContentOffset(CGPoint(x: 0, y: list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom), animated: false)
        }
    }

    private static func applyAppearance() {
        if let theme = option("Theme") {
            SettingsStore.shared.update { $0.theme = theme == "dark" ? .dark : (theme == "light" ? .light : .system) }
        }
    }

    /// Everything a demo capture shows besides the live-looking lists: the starred channels, the
    /// recently watched row and a clean slate for the settings a previous capture may have changed.
    private static func seedDemoState() {
        let highlights = option("Highlights") == "1"
        SettingsStore.shared.update {
            $0.chatOnly = false
            $0.highlightMentions = true
            $0.highlightWords = highlights ? ["clip", "song"] : nil
            $0.highlightUsers = highlights ? ["tobias_ward"] : nil
            $0.moderatorTools = DemoWorld.showsModeration
            $0.fontSizeDelta = option("ChatSize").flatMap(Int.init) ?? 0
        }
        UserDefaults.standard.removeObject(forKey: "channel.chatColumnWidth")
        let favoriteLogins = option("Favorites")?.split(separator: ",").map(String.init) ?? DemoWorld.favoriteLogins
        FavoritesStore.shared.seedForScreenshots(favoriteLogins.compactMap { login in
            DemoWorld.channel(login: login).map {
                FavoriteChannel(id: $0.id, login: $0.login, name: $0.name, addedAt: Date())
            }
        })
        WatchHistoryStore.shared.seedForScreenshots(DemoWorld.recentLogins.compactMap { login in
            DemoWorld.channel(login: login).map { WatchedChannel(id: $0.id, login: $0.login, name: $0.name) }
        })
        seedSearchTaste()
    }

    /// Poses what Search has learned: the categories of the demo's watch history, watched over the last days, and
    /// Twitch's top categories as they stood half a day ago, with a few that have climbed since.
    private static func seedSearchTaste() {
        var taste = CategoryTaste()
        let now = Date()
        for (index, login) in DemoWorld.recentLogins.enumerated() {
            guard let channel = DemoWorld.channel(login: login), let game = DemoWorld.game(id: channel.gameID) else { continue }
            taste.note(id: game.id, name: game.name, weight: CategoryTaste.watchWeight, at: now.addingTimeInterval(-Double(index) * 86_400))
        }
        let viewers = { (game: DemoGame) in DemoWorld.channels.filter { $0.gameID == game.id }.reduce(0) { $0 + $1.viewers } }
        let ranked = DemoWorld.games.sorted { viewers($0) > viewers($1) }
        var earlier = ranked
        for climber in [ranked[3], ranked[6], ranked[9]] {
            earlier.removeAll { $0.id == climber.id }
            earlier.append(climber)
        }
        var history = CategoryRankHistory()
        history.record(earlier.map { GameCategory(id: $0.id, name: $0.name, boxArtURLTemplate: "") }, at: now.addingTimeInterval(-12 * 3600))
        SearchTasteStore.shared.seedForScreenshots(taste, history: history)
    }

    static func perform(_ route: String, on tabBar: RootTabBarController, deepLinks: DeepLinkRouter) {
        let channel = option("Channel")
        switch route {
        case "top":
            tabBar.select(.top)
            if let turn = option("TurnAt").flatMap(Double.init) { requestLandscape(from: tabBar, after: turn) }
        case "categories":
            tabBar.select(.top)
            after(0.5) {
                let top = (tabBar.selectedViewController as? UINavigationController)?.viewControllers.first as? TopViewController
                top?.showCategoriesForScreenshot()
            }
        case "refreshtop", "opentop", "switchtop":
            tabBar.presentedViewController?.dismiss(animated: false)
            tabBar.select(.top)
            tabBar.selectedNavigationController?.popToRootViewController(animated: false)
            guard let top = tabBar.selectedNavigationController?.viewControllers.first as? TopViewController else { return }
            after(1.5) {
                switch route {
                case "refreshtop": top.refreshForScreenshot()
                case "opentop": top.openStreamForScreenshot(at: option("Index").flatMap(Int.init) ?? 1)
                default: top.showCategoriesForScreenshot()
                }
            }
            if route == "opentop" {
                let back = option("BackAt").flatMap(Double.init) ?? 5
                after(back) { tabBar.selectedNavigationController?.popViewController(animated: true) }
            }
            if route == "switchtop" { after(2.7) { top.showStreamsForScreenshot() } }
        case "game":
            tabBar.select(.top)
            let id = option("Game") ?? "9104"
            let name = DemoWorld.game(id: id)?.name ?? id
            let category = GameCategory(id: id, name: name, boxArtURLTemplate: DemoWorld.boxArtTemplate(gameID: id))
            tabBar.selectedNavigationController?.pushViewController(
                TopViewController(mode: .game(category), api: AppContainer.shared.api), animated: false)
        case "search":
            tabBar.showSearch()
            if let seconds = option("PickAt").flatMap(Double.init) {
                after(seconds) {
                    let search = tabBar.selectedNavigationController?.viewControllers.last { $0 is SearchViewController } as? SearchViewController
                    search?.openFirstChannelForScreenshot()
                }
                after(seconds + 6) { reportChannelChrome(of: tabBar) }
            }
            if let cycles = option("KeyboardCycles").flatMap(Int.init) {
                cycleKeyboard(in: tabBar, times: cycles, startingAfter: option("KeyboardAt").flatMap(Double.init) ?? 6)
            }
        case "settings":
            tabBar.select(.settings)
            if let page = option("SettingsPage") {
                after(0.6) {
                    let settings = tabBar.settingsNavigationController.viewControllers.first as? SettingsViewController
                    settings?.showPageForScreenshot(page, query: ScreenshotHarness.searchQuery)
                }
            }
            if option("Member") != nil { SupporterStore.shared.seedForScreenshots(supporter: true) }
            if let flips = option("FlipHyper").flatMap(Int.init) {
                for flip in 0..<flips {
                    after(2.5 + Double(flip) * 1.5) {
                        (tabBar.settingsNavigationController.topViewController as? SettingsPageViewController)?.flipSwitchForScreenshot(ScreenshotRouter.option("FlipID") ?? "hyperLowLatency")
                    }
                }
            }
            if let detent = option("HyperInfo") {
                after(1.4) {
                    let pose = option("HyperTaste")
                    if let pose { HyperTasteStore.shared.poseForScreenshots(pose == "tasting" ? "tasting:demo" : pose) }
                    let info = pose == nil
                        ? HyperLatencyInfoViewController()
                        : HyperLatencyInfoViewController(tasteLogin: "demo") { HyperTasteStore.shared.start(on: "demo") }
                    guard let host = tabBar.settingsNavigationController.topViewController else { return }
                    SheetShape.prepare(info, from: host)
                    if detent == "large" { info.sheetPresentationController?.selectedDetentIdentifier = .large }
                    host.present(info, animated: false)
                }
            }
        case "page":
            openPage(option("Page"), on: tabBar)
        case "support":
            tabBar.select(.settings)
            after(0.6) {
                let settings = tabBar.settingsNavigationController.viewControllers.first as? SettingsViewController
                settings?.showHelpForScreenshot()
            }
        case "supporter", "supporterowned":
            SupporterStore.shared.seedForScreenshots(supporter: route == "supporterowned")
            tabBar.select(.settings)
            after(0.6) {
                tabBar.settingsNavigationController.pushViewController(SupporterViewController(placement: .settings), animated: false)
            }
        case "gamepage":
            tabBar.select(.top)
            let id = option("Game") ?? "9104"
            let openAt = option("DetailOpenAt").flatMap(Double.init)
            Task {
                let found = try? await AppContainer.shared.api.categories(ids: [id]).first
                let category = found ?? GameCategory(id: id, name: DemoWorld.game(id: id)?.name ?? id, boxArtURLTemplate: DemoWorld.boxArtTemplate(gameID: id))
                after(openAt ?? 0) {
                    tabBar.selectedNavigationController?.pushViewController(GameDetailViewController(category: category), animated: openAt != nil)
                    poseDetailScrolls(on: tabBar, named: "gamepage")
                }
            }
        case "profilepage":
            tabBar.select(.top)
            let openAt = option("DetailOpenAt").flatMap(Double.init)
            after(openAt ?? 1.0) {
                let sheet = ProfileSheetViewController(login: option("Profile") ?? "kitsunetea", navigator: tabBar.selectedNavigationController)
                guard let host = tabBar.selectedNavigationController?.topViewController else { return }
                SheetShape.prepare(sheet, from: host)
                if option("SheetLarge") == "1" { sheet.sheetPresentationController?.selectedDetentIdentifier = .large }
                host.present(sheet, animated: openAt != nil)
                poseDetailScrolls(on: tabBar, named: "profilepage")
            }
        case "offer":
            after(Self.offerDelay) { tabBar.present(SupporterViewController.sheet(placement: .moment), animated: true) }
        case "library":
            poseLibrary(on: tabBar)
        case "favorites":
            tabBar.select(.favorites)
            if !DemoWorld.isActive {
                let logins = option("Favorites")?.split(separator: ",").map(String.init)
                Task { await seedLiveFavorites(logins ?? ScreenshotHarness.curatedFollowLogins) }
            }
            poseHearth(on: tabBar)
        case "videos":
            guard let channel else { return }
            Task {
                guard let user = try? await AppContainer.shared.api.user(login: channel) else { return }
                let videos = ChannelVideosViewController(broadcasterID: user.id, channelName: user.displayName)
                tabBar.selectedNavigationController?.pushViewController(videos, animated: false)
                if let segment = option("Segment").flatMap(Int.init) {
                    after(0.4) { videos.selectSegmentForScreenshot(segment) }
                }
            }
        case "studio":
            StudioLauncher.openSample(from: tabBar)
            if let moment = option("StudioMoment") {
                after(2.5) {
                    let navigation = tabBar.presentedViewController as? UINavigationController
                    (navigation?.viewControllers.first as? StudioViewController)?.showMomentForScreenshot(moment)
                }
            }
        case "studiosettings":
            tabBar.select(.settings)
            after(0.6) {
                tabBar.settingsNavigationController.pushViewController(StudioSettingsViewController(), animated: false)
            }
        case "studiopro":
            ScreenshotHarness.previewStudioPrices = true
            tabBar.present(StudioProViewController.sheet(), animated: false)
        case "clipsgate":
            let enterAt = option("EnterAt").flatMap(Double.init) ?? 3
            let leaveAt = option("ExitAt").flatMap(Double.init) ?? 6
            let cycles = max(option("Cycles").flatMap(Int.init) ?? 1, 1)
            let span = max(leaveAt - enterAt, 1) + 1
            for cycle in 0..<cycles {
                let base = Double(cycle) * span
                after(enterAt + base) { tabBar.select(.clips) }
                after(leaveAt + base) { tabBar.leaveClipsRoom() }
            }
        case "clipsroom":
            if option("ResetClips") != nil {
                Task { await DatabaseManager.shared.clearClipSeen() }
            }
            tabBar.select(.clips)
            if let seconds = option("ExitAt").flatMap(Double.init) {
                after(seconds) { tabBar.leaveClipsRoom() }
            }
            if let seconds = option("SearchAt").flatMap(Double.init) {
                after(seconds) { tabBar.showSearch() }
            }
            if let mode = option("ClipMode"), let seconds = option("ModeAt").flatMap(Double.init) ?? 8.0 as Double? {
                after(seconds) {
                    (tabBar.selectedNavigationController?.viewControllers.first as? ClipsViewController)?
                        .showModeForScreenshot(ClipFeedMode(rawValue: mode) ?? .top)
                }
            }
            if option("ClipsEmpty") != nil {
                after(9) {
                    (tabBar.selectedNavigationController?.viewControllers.first as? ClipsViewController)?
                        .poseEmptyForScreenshot()
                }
            }
            if option("ClipsCaughtUp") != nil {
                after(9) {
                    (tabBar.selectedNavigationController?.viewControllers.first as? ClipsViewController)?
                        .poseCaughtUpForScreenshot()
                }
            }
            if let loop = option("SwipeLoop").flatMap(Int.init) {
                after(option("SwipeAt").flatMap(Double.init) ?? 9) {
                    (tabBar.selectedNavigationController?.viewControllers.first as? ClipsViewController)?
                        .runSwipeLoopForScreenshot(count: loop, interval: 0.8)
                }
            }
            if let seconds = option("OpenChannelAt").flatMap(Double.init) {
                after(seconds) {
                    (tabBar.selectedNavigationController?.viewControllers.first as? ClipsViewController)?
                        .openChannelForScreenshot()
                }
            }
            if let seconds = option("End").flatMap(Double.init) {
                for offset in [0.0, 2.5] {
                    after(seconds + offset) {
                        (tabBar.selectedNavigationController?.viewControllers.first as? ClipsViewController)?
                            .showTrailerForScreenshot()
                    }
                }
            }
            if let seconds = option("PlayerSettingsAt").flatMap(Double.init) {
                after(seconds) {
                    (tabBar.selectedNavigationController?.viewControllers.first as? ClipsViewController)?
                        .showPlayerSettingsForScreenshot()
                }
            }
        case "clips":
            guard let channel else { return }
            if let loop = option("SwipeLoop").flatMap(Int.init) {
                after(option("SwipeAt").flatMap(Double.init) ?? 8) {
                    let feed = (tabBar.presentedViewController as? ClipFeedViewController)
                    feed?.runSwipeLoopForScreenshot(count: loop, interval: 0.8)
                }
            }
            Task {
                guard let user = try? await AppContainer.shared.api.user(login: channel),
                      let page = try? await AppContainer.shared.api.clips(broadcasterID: user.id, after: nil, first: 20),
                      !page.items.isEmpty else { return }
                let start = option("Index").flatMap(Int.init) ?? 0
                let pager = ClipPager(api: AppContainer.shared.api, broadcasterID: user.id, cursor: page.cursor, hasMore: page.cursor != nil)
                tabBar.present(ClipFeedViewController(clips: page.items, startIndex: start, pager: pager), animated: false)
            }
        case "streamclips":
            guard let channel else { return }
            tabBar.select(.following)
            openChannel(channel, deepLinks: deepLinks, tabBar: tabBar)
            after(4) {
                guard let page = tabBar.selectedNavigationController?.topViewController as? ChannelViewController else { return }
                page.openClipsForScreenshot()
            }
            after(8) {
                (tabBar.selectedNavigationController?.topViewController as? ChannelVideosViewController)?.playFirstClipForScreenshot()
            }
            if let turn = option("TurnAt").flatMap(Double.init) { requestLandscape(from: tabBar, after: turn) }
            let closeAt = option("ExitAt").flatMap(Double.init) ?? 15
            after(closeAt) { (tabBar.presentedViewController as? ClipFeedViewController)?.close() }
            let back = option("BackAt").flatMap(Double.init) ?? (closeAt + 3)
            after(back) { tabBar.selectedNavigationController?.popViewController(animated: true) }
            after(back + 2) { tabBar.selectedNavigationController?.popViewController(animated: true) }
            for (offset, name) in [(1.5, "list"), (3.5, "channel"), (5.5, "room")] {
                after(back - 2 + offset) {
                    let bar = tabBar.selectedNavigationController?.isNavigationBarHidden == false ? "shown" : "hidden"
                    MidgarLog.info("streamclips \(name): navigation bar \(bar)", category: .app)
                    snapshotWindow(of: tabBar, named: "streamclips-\(name)")
                }
            }
        case "sharepicture", "sharecompose", "sharesheet", "lineuppicker":
            poseSharing(route, on: tabBar, deepLinks: deepLinks)
        case "vod":
            guard let channel else { return }
            let info = DemoWorld.channel(login: channel)
            let index = option("Index") ?? "0"
            let vod = VideoOnDemand(
                id: "vod-\(channel)-\(index)",
                userID: info?.id ?? channel,
                userLogin: channel,
                userName: info?.name ?? channel,
                title: info?.title ?? String(localized: "Past Broadcast"),
                createdAt: DemoWorld.pastBegan(Int(index) ?? 0),
                publishedAt: DemoWorld.pastBegan(Int(index) ?? 0),
                thumbnailURLTemplate: "https://\(DemoWorld.host)/vod/\(channel)\(index)/%{width}x%{height}",
                viewCount: 0,
                durationSeconds: 7200,
                type: "archive"
            )
            tabBar.selectedNavigationController?.pushViewController(
                VODViewController(vod: vod), animated: false)
        case "open":
            if let target = option("URL"), let url = URL(string: target) {
                Task { await deepLinks.handle(url, from: tabBar) }
            }
        case "following":
            if DemoWorld.isActive {
                tabBar.select(.following)
            } else {
                ScreenshotHarness.seededFollow = true
                Task { await AuthService.shared.seedScreenshotAuth() }
            }
        case "alerts":
            after(1.5) {
                Task {
                    let live = (try? await AppContainer.shared.api.topStreams(after: nil, first: 20).items) ?? []
                    LiveAlertsViewController.poseForScreenshot(live: live)
                    tabBar.selectedNavigationController?.pushViewController(LiveAlertsViewController(), animated: false)
                }
            }
        case "notices":
            after(2) {
                Task {
                    let live = (try? await AppContainer.shared.api.topStreams(after: nil, first: 8).items) ?? []
                    await LiveAlertCenter.shared.notifyForTesting(live, crowd: true)
                }
            }
        case "inbox":
            after(2) {
                tabBar.select(.following)
                tabBar.selectedNavigationController?.pushViewController(LiveAlertsViewController(), animated: false)
            }
        case "alertchannels":
            after(2) {
                tabBar.select(.following)
                tabBar.selectedNavigationController?.pushViewController(LiveAlertChannelsViewController(), animated: false)
            }
        case "alertsprompt":
            tabBar.select(.top)
            after(0.6) { LiveAlertsPrompt.offerAfterSignIn(from: tabBar) }
        case "followingsignin":
            tabBar.select(.top)
            after(0.6) {
                tabBar.selectedNavigationController?.pushViewController(FollowingViewController(), animated: false)
            }
        case "moreapps":
            tabBar.select(.settings)
            after(0.8) {
                guard let top = tabBar.settingsNavigationController.topViewController else { return }
                Midgar.present(from: top, config: EmbrMidgar.shared.portalConfig)
            }
        case "profile":
            openChannel(channel, deepLinks: deepLinks, tabBar: tabBar)
            after(3.0) {
                let login = option("Profile") ?? "kitsunetea"
                let host = tabBar.selectedNavigationController?.topViewController
                host?.present(ProfileSheetViewController(login: login, navigator: tabBar.selectedNavigationController), animated: false)
            }
        case "usercard":
            ScreenshotHarness.channelPose = .chat
            openChannel(channel, deepLinks: deepLinks, tabBar: tabBar)
            after(5.0) {
                let host = tabBar.selectedNavigationController?.topViewController
                host.flatMap(chatController(in:))?.presentUserCardForScreenshot(login: option("Profile"))
            }
        case "chatters":
            ScreenshotHarness.channelPose = .chat
            openChannel(channel, deepLinks: deepLinks, tabBar: tabBar)
            after(Double(option("ChattersAt") ?? "") ?? 8.0) {
                let host = tabBar.selectedNavigationController?.topViewController
                host.flatMap(chatController(in:))?.presentChattersForScreenshot(
                    openCardOf: option("Profile"),
                    everyone: option("ChattersMode") == "everyone",
                    scrollToEnd: option("ChattersScroll") == "end"
                )
            }
        case "thread":
            ScreenshotHarness.channelPose = .chat
            openChannel(channel, deepLinks: deepLinks, tabBar: tabBar)
            after(Double(option("ThreadAt") ?? "") ?? 5.0) {
                let host = tabBar.selectedNavigationController?.topViewController
                host.flatMap(chatController(in:))?.presentThreadForScreenshot()
            }
        case "chats":
            let logins = option("Chats")?.split(separator: ",").map(String.init) ?? ["lumenfox", "pixelpilgrim", "northerncrane"]
            if DemoWorld.isActive {
                ChatsModel.shared.seedForScreenshots(logins.compactMap { login in
                    DemoWorld.channel(login: login).map { ChatsModel.Entry(id: $0.id, login: $0.login, name: $0.name) }
                })
            } else {
                Task { await seedLiveChats(count: Int(option("ChatCount") ?? "") ?? 3) }
            }
            tabBar.select(.chats)
            poseChatStyles(after: DemoWorld.isActive ? 0.5 : 6.0)
            (tabBar.selectedNavigationController?.viewControllers.first as? ChatsViewController)?.poseFootForScreenshot()
            if let picks = option("ChatPicks")?.split(separator: ",").compactMap({ Int($0) }) {
                after(option("ChatPickAt").flatMap(Double.init) ?? 6) {
                    (tabBar.selectedNavigationController?.viewControllers.first as? ChatsViewController)?
                        .pickForScreenshot(picks, every: option("ChatPickStep").flatMap(Double.init) ?? 1.6)
                }
            }
            if let sheet = option("Sheet") {
                after(8.0) {
                    (tabBar.selectedNavigationController?.viewControllers.first as? ChatsViewController)?.presentForScreenshot(sheet)
                }
            }
        case "modqueue":
            ScreenshotHarness.channelPose = .chat
            openChannel(channel, deepLinks: deepLinks, tabBar: tabBar)
            after(5.0) {
                let host = tabBar.selectedNavigationController?.topViewController
                host.flatMap(chatController(in:))?.presentModerationQueueForScreenshot()
            }
        case "highlights":
            tabBar.select(.settings)
            after(0.8) {
                tabBar.settingsNavigationController.pushViewController(HighlightsViewController(), animated: false)
            }
        case "floating", "floatingaudio":
            ScreenshotHarness.channelPose = route == "floatingaudio" ? .audio : .normal
            openChannel(channel, deepLinks: deepLinks, tabBar: tabBar)
            let popAt = option("PopAt").flatMap(Double.init) ?? 4.5
            after(popAt) {
                tabBar.selectedNavigationController?.popToRootViewController(animated: true)
            }
            poseFloatingPlayer(on: tabBar, after: popAt)
            if let reopenAt = option("ReopenAt").flatMap(Double.init) {
                after(reopenAt) { tabBar.reopenFloatingChannelForScreenshot() }
            }
        case "channel", "channelaudio", "channelchat", "channelfull", "channelfullchat":
            if let seconds = option("HyperSheet").flatMap(Double.init) { poseHyperSheet(on: tabBar, after: seconds) }
            let poses: [String: ScreenshotHarness.ChannelPose] = [
                "channelaudio": .audio, "channelchat": .chat,
                "channelfull": .fullscreen, "channelfullchat": .fullscreenChat
            ]
            ScreenshotHarness.channelPose = poses[route] ?? .normal
            if option("OpensFullscreen") == "1" { SettingsStore.shared.update { $0.opensStreamsFullscreen = true } }
            openChannel(channel, deepLinks: deepLinks, tabBar: tabBar)
            if let cycles = option("KeyboardCycles").flatMap(Int.init) {
                cycleKeyboard(in: tabBar, times: cycles, startingAfter: option("KeyboardAt").flatMap(Double.init) ?? 6)
            }
            if let card = option("Card") {
                after(option("CardAt").flatMap(Double.init) ?? 8) {
                    guard let chat = tabBar.selectedNavigationController?.topViewController.flatMap(chatController(in:)) else { return }
                    if card == "emote" {
                        chat.presentEmoteCardForScreenshot()
                    } else {
                        chat.presentUserCardForScreenshot(login: option("Profile"))
                    }
                }
            }
            if let seconds = option("TurnBack").flatMap(Double.init) {
                let turn = option("TurnAt").flatMap(Double.init) ?? 4
                requestLandscape(from: tabBar, after: turn)
                requestPortrait(from: tabBar, after: turn + seconds)
                after(turn + seconds + 2) { snapshotWindow(of: tabBar, named: "turnback") }
            }
        default: break
        }
    }

    /// Opens the Hyper sheet over the channel page after `-screenshotHyperSheet <seconds>`, as its badge does, then pulls it
    /// to its full height and back `-screenshotHyperPulls <n>` times, 1.5 s apart, and logs each.
    private static func poseHyperSheet(on tabBar: RootTabBarController, after seconds: Double) {
        after(seconds) {
            guard let page = tabBar.selectedNavigationController?.topViewController as? ChannelViewController else { return }
            page.videoController?.presentHyperInfo()
            MidgarLog.info("hyper sheet check: opened", category: .ui)
        }
        for pull in 0..<2 * (option("HyperPulls").flatMap(Int.init) ?? 1) {
            after(seconds + 1.5 * Double(pull + 1)) {
                guard let sheet = tabBar.selectedNavigationController?.topViewController?.presentedViewController?.sheetPresentationController else { return }
                let detent: UISheetPresentationController.Detent.Identifier = pull.isMultiple(of: 2) ? .large : .medium
                MidgarFrameWatch.shared.report("until the hyper sheet goes \(detent == .large ? "up" : "down")")
                sheet.animateChanges { sheet.selectedDetentIdentifier = detent }
            }
        }
    }

    /// Opens and closes the chat keyboard over and over on a channel page, for a screen recording of the keyboard's
    /// arrival: `-screenshotKeyboardCycles <n>`, starting `-screenshotKeyboardAt <seconds>` after launch.
    private static func cycleKeyboard(in tabBar: RootTabBarController, times: Int, startingAfter delay: Double) {
        for cycle in 0..<times {
            let start = delay + Double(cycle) * 3.5
            after(start) {
                guard let top = tabBar.presentedViewController ?? tabBar.selectedViewController else { return }
                KeyboardProbe.shared.watch(cycle: cycle, scene: tabBar.view.window?.windowScene)
                if let chat = chatController(in: top) {
                    chat.focusComposer()
                } else {
                    _ = firstTextInput(in: top.view)?.becomeFirstResponder()
                }
            }
            after(start + 2) {
                KeyboardProbe.shared.watch(cycle: cycle + 100, scene: tabBar.view.window?.windowScene)
                if let top = tabBar.presentedViewController ?? tabBar.selectedViewController, let chat = chatController(in: top) {
                    _ = chat.tapChatForTesting()
                } else {
                    tabBar.view.window?.endEditing(true)
                }
            }
        }
    }

    /// The first text field or text view under a view, for keyboard captures on screens without chat.
    private static func firstTextInput(in view: UIView) -> UIView? {
        if view is UITextField || view is UITextView { return view }
        for child in view.subviews {
            if let found = firstTextInput(in: child) { return found }
        }
        return nil
    }

    /// The chat inside a screen, however deep the screen nests it.
    static func chatController(in controller: UIViewController) -> ChatViewController? {
        if let chat = controller as? ChatViewController { return chat }
        for child in controller.children {
            if let chat = chatController(in: child) { return chat }
        }
        return nil
    }

    /// Opens a channel by login; `top` opens the busiest live Just Chatting channel, or the busiest of any.
    static func openChannel(_ login: String?, deepLinks: DeepLinkRouter, tabBar: RootTabBarController) {
        guard let login else { return }
        Task {
            var target = login
            if login == "top" {
                let streams = (try? await AppContainer.shared.api.topStreams(after: nil, first: 40).items) ?? []
                guard let pick = streams.first(where: { $0.gameName == "Just Chatting" }) ?? streams.first else { return }
                target = pick.userLogin
            }
            guard let url = URL(string: "embr://channel/\(target)") else { return }
            await deepLinks.handle(url, from: tabBar)
        }
    }

    static func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(work) }
    }

    /// Turns the window sideways for a capture. An iPad app only accepts this when its capture
    /// copy is marked full-screen (see docs/screenshots); the phone accepts it once a video page
    /// that allows landscape is showing, hence the delay.
    static func requestLandscape(from tabBar: RootTabBarController, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak tabBar] in
            guard let tabBar, let window = shotWindow(of: tabBar), let scene = window.windowScene else { return }
            if option("FakeTurn") == "1" {
                fakeTurn(window, toLandscape: true)
                return
            }
            OrientationCoordinator.phoneMask = [.portrait, .landscapeLeft, .landscapeRight]
            OrientationCoordinator.rotate(scene, to: .landscapeRight) { error in
                MidgarLog.notice("screenshot rotation refused: \(error.localizedDescription)", category: .app)
            }
        }
    }

    /// The window a capture draws, which is not always the tab bar's: a full-screen route covers it,
    /// and then the tab bar's view has no window at all.
    private static func shotWindow(of tabBar: RootTabBarController) -> UIWindow? {
        if let window = tabBar.view.window { return window }
        if let window = tabBar.presentedViewController?.view.window { return window }
        return UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
    }

    /// Draws the window into Library/Logs/<name>.png, beside the log `devicectl ... copy from` brings back. The frame
    /// watch reports the stretch up to here first and leaves the drawing out of the next one.
    /// What a channel page opened from Search shows above its player and what a tap on the player reaches.
    private static func reportChannelChrome(of tabBar: RootTabBarController) {
        guard let navigation = tabBar.selectedNavigationController, let window = tabBar.view.window,
              let page = navigation.topViewController as? ChannelViewController else { return }
        let point = page.view.convert(CGPoint(x: page.view.bounds.midX, y: page.view.safeAreaInsets.top + 150), to: window)
        let hit = window.hitTest(point, with: nil)
        let chain = sequence(first: hit, next: { $0?.superview }).prefix(6).compactMap { $0.map { String(describing: type(of: $0)) } }
        MidgarLog.info("search channel: navigation bar hidden \(navigation.isNavigationBarHidden), bar on screen \(navigation.navigationBar.window != nil && !navigation.navigationBar.isHidden), player tap reaches \(chain.joined(separator: " < ")), page bar shown \(!page.playerChrome.isHidden && page.playerChrome.alpha > 0.5)", category: .app)
        snapshotWindow(of: tabBar, named: "search-channel")
    }

    /// Scrolls a game page or profile to each of `SHOT_DETAILSCROLLS` (points, comma separated) from `SHOT_DETAILSCROLLAT`
    /// seconds, `SHOT_DETAILSTEP` apart, and draws the window at each into `Library/Logs/<name>-<n>.png`.
    private static func poseDetailScrolls(on tabBar: RootTabBarController, named name: String) {
        guard let offsets = option("DetailScrolls")?.split(separator: ",").compactMap({ Double($0) }), !offsets.isEmpty else { return }
        let start = option("DetailScrollAt").flatMap(Double.init) ?? 8
        let step = option("DetailStep").flatMap(Double.init) ?? 1.5
        for (index, offset) in offsets.enumerated() {
            after(start + Double(index) * step) {
                let host = tabBar.selectedNavigationController?.presentedViewController ?? tabBar.selectedNavigationController?.topViewController
                guard let page = host.flatMap({ firstDetailPage(in: $0.view) }) else { return }
                let maxOffset = max(page.scrollView.contentSize.height + page.scrollView.adjustedContentInset.bottom - page.scrollView.bounds.height, 0)
                page.scrollView.setContentOffset(CGPoint(x: 0, y: min(offset, maxOffset)), animated: option("DetailAnimated") == "1")
                after(0.8) { snapshotWindow(of: tabBar, named: "\(name)-\(index)") }
                MidgarLog.info("detail pose \(name)-\(index): offset \(Int(min(offset, maxOffset))) of \(Int(page.scrollView.contentSize.height))", category: .app)
            }
        }
    }

    private static func firstDetailPage(in view: UIView) -> DetailPageView? {
        if let page = view as? DetailPageView { return page }
        for child in view.subviews {
            if let page = firstDetailPage(in: child) { return page }
        }
        return nil
    }

    private static func snapshotWindow(of tabBar: RootTabBarController, named name: String) {
        guard let window = shotWindow(of: tabBar),
              let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appending(path: "Logs") else { return }
        MidgarFrameWatch.shared.report("until snapshot \(name)")
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? image.pngData()?.write(to: logs.appending(path: "\(name).png"))
        MidgarLog.info("snapshot \(name): \(window.bounds.size)", category: .app)
        MidgarFrameWatch.shared.disregardWhatJustRan()
    }

    /// Turns the window back upright, for checking what a trip to landscape leaves behind.
    static func requestPortrait(from tabBar: RootTabBarController, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak tabBar] in
            guard let window = tabBar?.view.window, let scene = window.windowScene else { return }
            if option("FakeTurn") == "1" {
                fakeTurn(window, toLandscape: false)
                return
            }
            OrientationCoordinator.rotate(scene, to: .portrait) { error in
                MidgarLog.notice("screenshot rotation refused: \(error.localizedDescription)", category: .app)
            }
        }
    }

    /// A headless simulator never turns its display, so `-screenshotFakeTurn 1` swaps the window's sides inside an
    /// animation instead, which lays every page out at the turned size the way a rotation's animation does.
    private static func fakeTurn(_ window: UIWindow, toLandscape landscape: Bool) {
        let screen = window.screen.bounds.size
        let long = max(screen.width, screen.height)
        let short = min(screen.width, screen.height)
        UIView.animate(withDuration: 0.3) {
            window.frame = CGRect(origin: .zero, size: landscape ? CGSize(width: long, height: short) : CGSize(width: short, height: long))
            window.layoutIfNeeded()
        }
    }

    /// `-screenshotChatStyles <template>,<template>…` dresses the open chats in order, in memory only (`-` leaves one
    /// plain), and `-screenshotStyleWorn <template>` wears one in the first chat as today's try; with `-screenshotMember 1`
    /// the viewer is posed as a Founding Member, who keeps the looks.
    private static func poseChatStyles(after seconds: Double) {
        let templates = option("ChatStyles")?.split(separator: ",").map(String.init) ?? []
        let worn = option("StyleWorn").flatMap(ChatStyle.template(id:))
        guard !templates.isEmpty || worn != nil else { return }
        if option("Member") != nil { SupporterStore.shared.seedForScreenshots(supporter: true) }
        after(seconds) {
            let entries = ChatsModel.shared.entries
            var styles: [String: ChatStyle] = [:]
            for (entry, id) in zip(entries, templates) {
                if let template = ChatStyle.template(id: id) { styles[entry.id] = ChatStyle.plain.wearing(template) }
            }
            ChatStyleStore.shared.poseForScreenshots(styles, worn: worn.flatMap { template in entries.first.map { ($0.id, template.style) } })
        }
    }

    /// Opens the chats of the busiest live channels in memory only, to try several real chats on one connection.
    private static func seedLiveChats(count: Int) async {
        let streams = (try? await AppContainer.shared.api.topStreams(after: nil, first: count).items) ?? []
        ChatsModel.shared.seedForScreenshots(streams.map { ChatsModel.Entry(id: $0.userID, login: $0.userLogin, name: $0.userName) })
    }

    /// `-screenshotHearthIgnite <seconds>` makes the first coal in the Favorites hearth go live then,
    /// `-screenshotHearthStir <seconds>` drags a finger through the fire for four seconds from then, and
    /// `-screenshotHearthReads <seconds>` logs what VoiceOver reads in it then, `-screenshotHearthPlay <seconds>` pokes
    /// four favorites 1.6 s apart so each plays a sound, and `-screenshotHearthThrow <seconds>` throws a coal.
    private static func poseHearth(on tabBar: RootTabBarController) {
        let favoritesPage = {
            (tabBar.selectedNavigationController?.viewControllers.first as? FavoritesViewController)
        }
        if let seconds = option("HearthIgnite").flatMap(Double.init) {
            after(seconds) { favoritesPage()?.poseIgnitionForScreenshot() }
        }
        if let seconds = option("HearthStir").flatMap(Double.init) {
            after(seconds) { favoritesPage()?.poseStirForScreenshot(seconds: 4) }
        }
        if let seconds = option("HearthReads").flatMap(Double.init) {
            after(seconds) { favoritesPage()?.logHearthReadingForScreenshot() }
        }
        if let seconds = option("HearthPlay").flatMap(Double.init) {
            after(seconds) { favoritesPage()?.posePlayForScreenshot(count: 4) }
        }
        if let seconds = option("HearthThrow").flatMap(Double.init) {
            after(seconds) { favoritesPage()?.poseThrowForScreenshot() }
        }
    }

    /// Stars the given channels in memory only, resolving their ids live.
    private static func seedLiveFavorites(_ logins: [String]) async {
        var seeded: [FavoriteChannel] = []
        for login in logins {
            guard let user = try? await AppContainer.shared.api.user(login: login) else { continue }
            seeded.append(FavoriteChannel(id: user.id, login: user.login, name: user.displayName, addedAt: Date()))
        }
        FavoritesStore.shared.seedForScreenshots(seeded)
    }
}
/// Logs, frame by frame for a moment after the keyboard is asked for, where every keyboard-hosting view sits on
/// screen, so a keyboard that flashes in the wrong place shows up in `embr.log` on a real device.
@MainActor
final class KeyboardProbe: NSObject {
    static let shared = KeyboardProbe()
    private var link: CADisplayLink?
    private var started = CFAbsoluteTimeGetCurrent()
    private var cycle = 0
    private weak var scene: UIWindowScene?

    func watch(cycle: Int, scene: UIWindowScene?) {
        link?.invalidate()
        self.cycle = cycle
        self.scene = scene
        started = CFAbsoluteTimeGetCurrent()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = MidgarFrameRate.follow.range()
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        let elapsed = CFAbsoluteTimeGetCurrent() - started
        guard elapsed < 0.9, let scene else {
            link?.invalidate()
            link = nil
            return
        }
        for window in scene.windows {
            record(window, in: window, depth: 0, elapsed: elapsed)
        }
    }

    private func record(_ view: UIView, in window: UIWindow, depth: Int, elapsed: Double) {
        let name = String(describing: type(of: view))
        let interesting = ["InputSetHost", "ChatInputView", "ChatBeamView", "ModerationBar"].contains { name.contains($0) }
        if interesting, !view.isHidden {
            let shown = view.layer.presentation() ?? view.layer
            let target = window.layer.presentation() ?? window.layer
            let frame = shown.convert(shown.bounds, to: target)
            MidgarLog.notice(String(format: "kbprobe c%d t%.3f %@ in %@ y=%.0f h=%.0f w=%.0f a=%.2f", cycle, elapsed, name, String(describing: type(of: window)), frame.minY, frame.height, frame.width, shown.opacity), category: .app)
        }
        guard depth < 40, !(view is UICollectionView) else { return }
        for child in view.subviews { record(child, in: window, depth: depth + 1, elapsed: elapsed) }
    }
}
#endif
