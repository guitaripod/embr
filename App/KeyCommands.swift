import UIKit

/// A screen with something on it Escape puts away before the window's own states are reached: a search being
/// edited, a video page posing as full screen.
@MainActor
protocol EscapeDismissing: AnyObject {
    var canDismissWithEscape: Bool { get }
    func dismissWithEscape()
}

/// Menu-bar and hardware-keyboard commands: a Go menu for the tabs and a Playback menu for what is playing. They
/// are handled by the app delegate, the last responder in every chain, so they work whatever holds focus; each is
/// enabled only while the screen it acts on is visible, and the single-key playback commands step aside while the
/// viewer is typing in chat.
@MainActor
enum KeyCommands {
    private static let goMenu = UIMenu.Identifier("com.guitaripod.embr.go")
    private static let playbackMenu = UIMenu.Identifier("com.guitaripod.embr.playback")

    static func build(into builder: UIMenuBuilder) {
        builder.insertSibling(makeGoMenu(), afterMenu: .view)
        builder.insertSibling(makePlaybackMenu(), afterMenu: goMenu)
    }

    /// Numbered in the order the tabs appear, which depends on whether the viewer is signed in.
    /// Each action may appear only once in the main menu, and ⌘F and ⌘, belong to the system's
    /// Find and Settings items, so the tabs keep to numbers.
    private static func makeGoMenu() -> UIMenu {
        let tabs = activeRoot?.orderedTabs ?? [.top, .favorites, .search, .settings]
        let numbered = tabs.enumerated().map { index, tab in
            UIKeyCommand(title: title(for: tab), action: selector(for: tab), input: String(index + 1), modifierFlags: .command)
        }
        return UIMenu(title: String(localized: "Go"), identifier: goMenu, children: numbered)
    }

    private static func makePlaybackMenu() -> UIMenu {
        let playPause = UIKeyCommand(
            title: String(localized: "Play/Pause"),
            action: #selector(AppDelegate.togglePlayback(_:)),
            input: " ",
            modifierFlags: []
        )
        playPause.wantsPriorityOverSystemBehavior = true
        let mute = UIKeyCommand(
            title: String(localized: "Mute"),
            action: #selector(AppDelegate.toggleMuteCommand(_:)),
            input: "m",
            modifierFlags: []
        )
        let fullscreen = UIKeyCommand(
            title: String(localized: "Full Screen"),
            action: #selector(AppDelegate.toggleVideoFullscreen(_:)),
            input: "f",
            modifierFlags: []
        )
        let chat = UIKeyCommand(
            title: String(localized: "Show Chat"),
            action: #selector(AppDelegate.toggleFullscreenChatCommand(_:)),
            input: "c",
            modifierFlags: []
        )
        let subtitles = UIKeyCommand(
            title: SubtitleCopy.show,
            action: #selector(AppDelegate.toggleSubtitlesCommand(_:)),
            input: "t",
            modifierFlags: []
        )
        let exit = UIKeyCommand(
            title: String(localized: "Back"),
            action: #selector(AppDelegate.escape(_:)),
            input: UIKeyCommand.inputEscape,
            modifierFlags: []
        )
        exit.attributes = .hidden
        let skipBack = UIKeyCommand(
            title: String(localized: "Skip Back 10 Seconds"),
            action: #selector(AppDelegate.skipBackCommand(_:)),
            input: UIKeyCommand.inputLeftArrow,
            modifierFlags: []
        )
        skipBack.wantsPriorityOverSystemBehavior = true
        let skipForward = UIKeyCommand(
            title: String(localized: "Skip Forward 10 Seconds"),
            action: #selector(AppDelegate.skipForwardCommand(_:)),
            input: UIKeyCommand.inputRightArrow,
            modifierFlags: []
        )
        skipForward.wantsPriorityOverSystemBehavior = true
        let previousClip = UIKeyCommand(
            title: String(localized: "Previous Clip", comment: "Playback menu, Clips room"),
            action: #selector(AppDelegate.previousClipCommand(_:)),
            input: UIKeyCommand.inputUpArrow,
            modifierFlags: []
        )
        previousClip.wantsPriorityOverSystemBehavior = true
        let nextClip = UIKeyCommand(
            title: String(localized: "Next Clip", comment: "Playback menu, Clips room"),
            action: #selector(AppDelegate.nextClipCommand(_:)),
            input: UIKeyCommand.inputDownArrow,
            modifierFlags: []
        )
        nextClip.wantsPriorityOverSystemBehavior = true
        let favorite = UIKeyCommand(
            title: String(localized: "Add to Favorites"),
            action: #selector(AppDelegate.toggleFavoriteCommand(_:)),
            input: "d",
            modifierFlags: .command
        )
        return UIMenu(
            title: String(localized: "Playback"),
            identifier: playbackMenu,
            children: [
                UIMenu(options: .displayInline, children: [playPause, mute, skipBack, skipForward, previousClip, nextClip]),
                UIMenu(options: .displayInline, children: [fullscreen, chat, subtitles, exit]),
                UIMenu(options: .displayInline, children: [favorite])
            ]
        )
    }

    private static func title(for tab: RootTabBarController.Tab) -> String {
        EmbrSidebarOutline.title(of: tab)
    }

    private static func selector(for tab: RootTabBarController.Tab) -> Selector {
        switch tab {
        case .clips: return #selector(AppDelegate.goToClips(_:))
        case .following: return #selector(AppDelegate.goToFollowing(_:))
        case .favorites: return #selector(AppDelegate.goToFavorites(_:))
        case .library: return #selector(AppDelegate.goToLibrary(_:))
        case .top: return #selector(AppDelegate.goToTop(_:))
        case .chats: return #selector(AppDelegate.goToChats(_:))
        case .search: return #selector(AppDelegate.goToSearch(_:))
        case .settings: return #selector(AppDelegate.goToSettings(_:))
        }
    }

    static var activeRoot: RootTabBarController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.filter { !($0.delegate is StreamSceneDelegate) }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.lazy.compactMap { $0.rootViewController as? RootTabBarController }.first
    }

    /// The channel page of the stream window in front on iPad, unless a sheet covers it, so the keyboard's playback
    /// shortcuts work in the window being watched.
    private static var activeStreamWindowPage: ChannelViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.delegate is StreamSceneDelegate }
        guard let window = scene?.keyWindow, window.rootViewController?.presentedViewController == nil,
              let navigation = window.rootViewController as? UINavigationController else { return nil }
        return navigation.topViewController as? ChannelViewController
    }

    /// The channel page or standalone video on top of the selected tab, unless a sheet covers it.
    static var visiblePlayback: (channel: ChannelViewController?, player: VideoViewController)? {
        if let page = activeStreamWindowPage {
            return page.player.map { (page, $0) }
        }
        guard presentedSheet() == nil, let root = activeRoot,
              let top = root.selectedNavigationController?.topViewController else { return nil }
        if let channel = top as? ChannelViewController, let player = channel.player {
            return (channel, player)
        }
        if let player = top as? VideoViewController {
            return (nil, player)
        }
        return nil
    }

    /// The tape in the Clips room, or a clip feed opened from a channel's videos, unless a sheet covers it.
    static var visibleClipFeed: ClipFeedViewController? {
        if let presented = presentedClipFeed() { return presented }
        guard presentedSheet() == nil, let root = activeRoot,
              let room = root.selectedNavigationController?.topViewController as? ClipsViewController else { return nil }
        return room.visibleFeed
    }

    /// The page on top of the room in front, which Escape acts on when nothing is playing over it.
    private static var visibleScreen: UIViewController? {
        guard let root = activeRoot else { return nil }
        return root.selectedNavigationController?.topViewController ?? root.selectedViewController
    }

    static func tab(for action: Selector) -> RootTabBarController.Tab? {
        RootTabBarController.Tab.allCases.first { selector(for: $0) == action }
    }

    static let playbackActions: Set<Selector> = [
        #selector(AppDelegate.togglePlayback(_:)),
        #selector(AppDelegate.toggleMuteCommand(_:)),
        #selector(AppDelegate.toggleVideoFullscreen(_:)),
        #selector(AppDelegate.toggleFullscreenChatCommand(_:)),
        #selector(AppDelegate.toggleSubtitlesCommand(_:)),
        #selector(AppDelegate.escape(_:)),
        #selector(AppDelegate.toggleFavoriteCommand(_:)),
        #selector(AppDelegate.skipBackCommand(_:)),
        #selector(AppDelegate.skipForwardCommand(_:))
    ]

    /// Whether Escape has something to put away: a sheet, the tape, a full-screen picture, a search, or the page
    /// the viewer opened from a list.
    static var canEscape: Bool {
        if let sheet = presentedSheet() { return !sheet.isModalInPresentation }
        if visibleClipFeed != nil { return true }
        if let playback = visiblePlayback {
            if playback.channel?.isFullscreen == true { return true }
            if playback.player.isStandaloneFullscreen { return true }
        }
        guard let screen = visibleScreen else { return false }
        if let dismissible = screen as? EscapeDismissing, dismissible.canDismissWithEscape { return true }
        if screen is ChannelViewController { return true }
        return (screen.navigationController?.viewControllers.count ?? 0) > 1
    }

    /// Whether a command can act right now; nil for actions that are not these commands.
    static func canPerform(_ action: Selector) -> Bool? {
        if let tab = tab(for: action) {
            return activeRoot?.canSelect(tab) ?? false
        }
        if action == #selector(AppDelegate.nextClipCommand(_:)) || action == #selector(AppDelegate.previousClipCommand(_:)) {
            return visibleClipFeed != nil
        }
        guard playbackActions.contains(action) else { return nil }
        if action == #selector(AppDelegate.escape(_:)) {
            return canEscape
        }
        if let playback = visiblePlayback {
            if playback.channel?.isEditingText == true, action != #selector(AppDelegate.toggleFavoriteCommand(_:)) {
                return false
            }
            switch action {
            case #selector(AppDelegate.toggleFavoriteCommand(_:)):
                return playback.channel != nil
            case #selector(AppDelegate.toggleFullscreenChatCommand(_:)):
                return playback.channel?.isFullscreen == true
            case #selector(AppDelegate.toggleSubtitlesCommand(_:)):
                return playback.player.subtitles != nil
            case #selector(AppDelegate.skipBackCommand(_:)), #selector(AppDelegate.skipForwardCommand(_:)):
                return playback.player.isSeekable
            default:
                return true
            }
        }
        guard let clips = visibleClipFeed else { return false }
        switch action {
        case #selector(AppDelegate.togglePlayback(_:)), #selector(AppDelegate.toggleMuteCommand(_:)):
            return clips.currentClip != nil
        case #selector(AppDelegate.skipBackCommand(_:)), #selector(AppDelegate.skipForwardCommand(_:)):
            return clips.canSeekClip
        default:
            return false
        }
    }

    /// Titles that follow state, so the menu reads "Pause" while playing and "Unmute" while muted.
    static func validate(_ command: UICommand) {
        if visiblePlayback == nil, let clips = visibleClipFeed {
            switch command.action {
            case #selector(AppDelegate.togglePlayback(_:)):
                command.title = clips.isClipPlaying ? String(localized: "Pause") : String(localized: "Play")
            case #selector(AppDelegate.toggleMuteCommand(_:)):
                command.title = clips.isClipMuted ? String(localized: "Unmute") : String(localized: "Mute")
            default:
                break
            }
            return
        }
        guard let playback = visiblePlayback else { return }
        switch command.action {
        case #selector(AppDelegate.togglePlayback(_:)):
            command.title = playback.player.isPlaying ? String(localized: "Pause") : String(localized: "Play")
        case #selector(AppDelegate.toggleMuteCommand(_:)):
            command.title = playback.player.isMuted ? String(localized: "Unmute") : String(localized: "Mute")
        case #selector(AppDelegate.toggleVideoFullscreen(_:)):
            let fullscreen = playback.channel?.isFullscreen == true || playback.player.isStandaloneFullscreen
            command.title = fullscreen ? String(localized: "Exit Full Screen") : String(localized: "Full Screen")
        case #selector(AppDelegate.toggleFullscreenChatCommand(_:)):
            let visible = playback.channel?.isFullscreenChatVisible == true
            command.title = visible ? String(localized: "Hide Chat") : String(localized: "Show Chat")
        case #selector(AppDelegate.toggleSubtitlesCommand(_:)):
            let isOn = playback.player.subtitles.map { $0.choice != .off } ?? false
            command.title = isOn ? SubtitleCopy.hide : SubtitleCopy.show
        case #selector(AppDelegate.toggleFavoriteCommand(_:)):
            let favorite = playback.channel.map { FavoritesStore.shared.isFavorite($0.broadcasterID) } ?? false
            command.title = favorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites")
        default:
            break
        }
    }

    /// Closes what is on top of the page in the order the viewer sees it, then goes back the way they came.
    static func escape() {
        if let feed = presentedClipFeed() {
            feed.close()
            return
        }
        if let sheet = presentedSheet() {
            guard !sheet.isModalInPresentation else { return }
            sheet.dismiss(animated: true)
            return
        }
        if let feed = visibleClipFeed {
            feed.close()
            return
        }
        if let playback = visiblePlayback {
            if playback.channel?.isFullscreen == true {
                playback.channel?.exitFullscreen()
                return
            }
            if playback.player.isStandaloneFullscreen {
                playback.player.setStandaloneFullscreen(false)
                return
            }
        }
        guard let screen = visibleScreen else { return }
        if let dismissible = screen as? EscapeDismissing, dismissible.canDismissWithEscape {
            dismissible.dismissWithEscape()
            return
        }
        if let channel = screen as? ChannelViewController {
            channel.goBack()
            return
        }
        if let navigation = screen.navigationController, navigation.viewControllers.count > 1 {
            navigation.popViewController(animated: true)
        }
    }

    /// The sheet covering the room in front, wherever in the page's hierarchy it was presented from.
    private static func presentedSheet() -> UIViewController? {
        guard let root = activeRoot else { return nil }
        if let presented = root.presentedViewController {
            return deepest(from: presented)
        }
        for child in root.children {
            if let presented = presentedSheet(in: child) {
                return deepest(from: presented)
            }
        }
        return nil
    }

    /// A clip feed that is itself the topmost presentation, as when a channel's videos open one.
    private static func presentedClipFeed() -> ClipFeedViewController? {
        guard let top = presentedSheet() else { return nil }
        if let feed = top as? ClipFeedViewController { return feed }
        if let navigation = top as? UINavigationController, let feed = navigation.topViewController as? ClipFeedViewController {
            return feed
        }
        return nil
    }

    private static func presentedSheet(in controller: UIViewController) -> UIViewController? {
        if let presented = controller.presentedViewController { return presented }
        for child in controller.children {
            if let presented = presentedSheet(in: child) { return presented }
        }
        return nil
    }

    private static func deepest(from controller: UIViewController) -> UIViewController {
        var top = controller
        while let next = top.presentedViewController { top = next }
        return top
    }
}

extension AppDelegate {
    @objc func goToClips(_ sender: Any?) { KeyCommands.activeRoot?.select(.clips) }
    @objc func goToFollowing(_ sender: Any?) { KeyCommands.activeRoot?.select(.following) }
    @objc func goToFavorites(_ sender: Any?) { KeyCommands.activeRoot?.select(.favorites) }
    @objc func goToLibrary(_ sender: Any?) { KeyCommands.activeRoot?.select(.library) }
    @objc func goToTop(_ sender: Any?) { KeyCommands.activeRoot?.select(.top) }
    @objc func goToChats(_ sender: Any?) { KeyCommands.activeRoot?.select(.chats) }
    @objc func goToSearch(_ sender: Any?) {
        KeyCommands.activeRoot?.showSearch()
    }
    @objc func goToSettings(_ sender: Any?) { KeyCommands.activeRoot?.select(.settings) }

    @objc func togglePlayback(_ sender: Any?) {
        if let playback = KeyCommands.visiblePlayback {
            playback.player.togglePlayPause()
            return
        }
        KeyCommands.visibleClipFeed?.togglePlayback()
    }

    @objc func toggleMuteCommand(_ sender: Any?) {
        if let playback = KeyCommands.visiblePlayback {
            playback.player.toggleMute()
            return
        }
        KeyCommands.visibleClipFeed?.toggleMute()
    }

    @objc func toggleVideoFullscreen(_ sender: Any?) {
        KeyCommands.visiblePlayback?.player.toggleFullscreen()
    }

    @objc func toggleFullscreenChatCommand(_ sender: Any?) {
        KeyCommands.visiblePlayback?.channel?.toggleFullscreenChat()
    }

    @objc func toggleSubtitlesCommand(_ sender: Any?) {
        KeyCommands.visiblePlayback?.player.subtitles?.toggle()
    }

    @objc func escape(_ sender: Any?) {
        KeyCommands.escape()
    }

    @objc func skipBackCommand(_ sender: Any?) {
        if let playback = KeyCommands.visiblePlayback {
            playback.player.skip(by: -10)
            return
        }
        KeyCommands.visibleClipFeed?.skip(by: -10)
    }

    @objc func skipForwardCommand(_ sender: Any?) {
        if let playback = KeyCommands.visiblePlayback {
            playback.player.skip(by: 10)
            return
        }
        KeyCommands.visibleClipFeed?.skip(by: 10)
    }

    @objc func previousClipCommand(_ sender: Any?) {
        KeyCommands.visibleClipFeed?.previousClip()
    }

    @objc func nextClipCommand(_ sender: Any?) {
        KeyCommands.visibleClipFeed?.nextClip()
    }

    @objc func toggleFavoriteCommand(_ sender: Any?) {
        KeyCommands.visiblePlayback?.channel?.toggleFavoriteFromCommand()
    }
}
