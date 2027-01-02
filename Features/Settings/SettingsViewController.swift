import UIKit
import Combine
import UserNotifications
import EmbrCore
import MidgarBoardUI
import MidgarKit
import MidgarCore

/// Embr's settings, laid out as the system Settings app: the Twitch account card on top, Founding Member, then one
/// row per area opening its own page, a search across every setting, and the More Apps card at the bottom.
@MainActor
final class SettingsViewController: SettingsPageViewController {
    let store: SettingsStore
    private let auth: AuthService
    private let refresh: PassthroughSubject<Void, Never>
    private let pageChanges: AnyPublisher<Void, Never>
    private(set) var authState: AuthState = .anonymous
    var notificationStatus: UNAuthorizationStatus?
    private var avatar: UIImage?
    private var avatarUserID: String?
    private var enablingModeratorTools = false
    weak var gestureDemo: GestureDemoView?
    weak var floatingDemo: FloatingDemoView?
    weak var leavingChoices: FloatingChoicesView?
    weak var floatingChatChoices: FloatingChoicesView?
    /// The languages subtitles can be translated into, once they are known.
    var subtitleTargets: [Locale.Language] = []
    private var observers = Set<AnyCancellable>()

    init(store: SettingsStore = .shared, auth: AuthService = .shared) {
        self.store = store
        self.auth = auth
        let refresh = PassthroughSubject<Void, Never>()
        self.refresh = refresh
        let changes = store.changes.map { _ in () }
            .merge(with: refresh, SupporterStore.shared.changes, LiveAlertCenter.shared.changes, SubtitleLookStore.shared.changes)
            .eraseToAnyPublisher()
        self.pageChanges = changes
        super.init(title: String(localized: "Settings"), changes: changes) { page in
            (page as? SettingsViewController)?.rootSections() ?? []
        }
        navigationItem.largeTitleDisplayMode = .always
        tabBarItem = UITabBarItem(
            title: String(localized: "Settings"),
            image: UIImage(systemName: "gearshape"),
            selectedImage: UIImage(systemName: "gearshape.fill")
        )
        searchEntries = { [weak self] in self?.allSearchEntries() ?? [] }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        auth.statePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                self.authState = state
                self.loadAvatar()
                self.refresh.send()
            }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.readNotificationStatus() }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: MidgarBugBoard.didChange)
            .sink { [weak self] _ in self?.refresh.send() }
            .store(in: &observers)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("settings")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        loadAvatar()
        readNotificationStatus()
        loadSubtitleTargets()
    }

    /// Has every page draw what changed outside the settings themselves.
    func redrawPages() {
        refresh.send()
    }

    #if DEBUG
    func showHelpForScreenshot() {
        navigationController?.pushViewController(makePage(Page.help), animated: false)
    }

    /// Opens one page for a screenshot, by its name in `Page`, or searches the root for `query`.
    func showPageForScreenshot(_ name: String, query: String?) {
        if let page = Page.allCases.first(where: { "\($0)" == name }) {
            navigationController?.pushViewController(makePage(page), animated: false)
        } else if let query, let search = navigationItem.searchController {
            search.isActive = true
            search.searchBar.text = query
        }
    }
    #endif

    /// Opens Settings › Notifications, as iOS Settings' link under Embr's notifications does.
    func showNotifications(animated: Bool) {
        navigationController?.pushViewController(makePage(.notifications), animated: animated)
    }

    /// Reads whether iOS lets Embr notify, which the Notifications page shows and acts on.
    func readNotificationStatus() {
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard status != self.notificationStatus else { return }
            self.notificationStatus = status
            self.refresh.send()
        }
    }

    /// The areas with a page of their own, in the order they appear.
    private enum Page: CaseIterable {
        case general, home, chat, video, floating, subtitles, fullscreen, gestures, notifications, safety, help, about, account

        var title: String {
            switch self {
            case .general: String(localized: "General")
            case .home: String(localized: "Home")
            case .chat: String(localized: "Chat")
            case .video: String(localized: "Video")
            case .floating: String(localized: "Floating Player")
            case .subtitles: SubtitleCopy.title
            case .fullscreen: String(localized: "Full Screen")
            case .gestures: String(localized: "Gestures")
            case .notifications: String(localized: "Notifications")
            case .safety: String(localized: "Safety & Moderation")
            case .help: String(localized: "Help & Feedback")
            case .about: String(localized: "About")
            case .account: String(localized: "Account")
            }
        }

        var icon: SettingsIcon {
            switch self {
            case .general: SettingsIcon(symbol: "gearshape.fill", color: .systemGray)
            case .home: SettingsIcon(symbol: "house.fill", color: .systemBlue)
            case .chat: SettingsIcon(symbol: "bubble.left.and.bubble.right.fill", color: .systemPurple)
            case .video: SettingsIcon(symbol: "play.rectangle.fill", color: .systemRed)
            case .floating: SettingsIcon(symbol: "pip.fill", color: .systemBlue)
            case .subtitles: SettingsIcon(symbol: "captions.bubble.fill", color: .systemGreen)
            case .fullscreen: SettingsIcon(symbol: "arrow.up.left.and.arrow.down.right", color: .systemOrange)
            case .gestures: SettingsIcon(symbol: "hand.draw.fill", color: .systemPink)
            case .notifications: SettingsIcon(symbol: "bell.badge.fill", color: NoticePalette.tile)
            case .safety: SettingsIcon(symbol: "hand.raised.fill", color: .systemIndigo)
            case .help: SettingsIcon(symbol: "questionmark.circle.fill", color: .systemTeal)
            case .about: SettingsIcon(symbol: "info.circle.fill", color: .systemGray)
            case .account: SettingsIcon(symbol: "person.crop.circle.fill", color: .systemPurple)
            }
        }
    }

    private func sections(for page: Page) -> [SettingsSection] {
        switch page {
        case .general: generalSections()
        case .home: homeSections()
        case .chat: chatSections()
        case .video: videoSections()
        case .floating: floatingSections()
        case .subtitles: ListeningLanguages.isOffered ? subtitleSections() : []
        case .fullscreen: fullscreenSections()
        case .gestures: gestureSections()
        case .notifications: notificationSections()
        case .safety: safetySections()
        case .help: helpSections()
        case .about: aboutSections()
        case .account: accountSections()
        }
    }

    private func makePage(_ page: Page) -> SettingsPageViewController {
        let controller = SettingsPageViewController(title: page.title, changes: pageChanges) { [weak self] _ in
            self?.sections(for: page) ?? []
        }
        controller.navigationItem.largeTitleDisplayMode = .never
        return controller
    }

    private func pageLink(_ page: Page, value: String? = nil) -> SettingsItem {
        SettingsItem(id: "page.\(page)", title: page.title, icon: page.icon, kind: .link(value: value) { [weak self] presenter in
            guard let self else { return }
            presenter.navigationController?.pushViewController(self.makePage(page), animated: true)
        })
    }

    func push(_ controller: UIViewController, from presenter: UIViewController) {
        presenter.navigationController?.pushViewController(controller, animated: true)
    }

    private func rootSections() -> [SettingsSection] {
        [
            SettingsSection(id: "root.midgar", items: [midgarCards()]),
            SettingsSection(id: "root.account", items: [accountCard()]),
            SettingsSection(id: "root.supporter", items: [supporterItem(), studioItem()]),
            SettingsSection(id: "root.app", items: [pageLink(.general), pageLink(.home), pageLink(.chat), pageLink(.video)] + (ListeningLanguages.isOffered ? [pageLink(.subtitles)] : []) + [pageLink(.fullscreen), pageLink(.notifications)]),
            SettingsSection(id: "root.safety", items: [pageLink(.safety)]),
            SettingsSection(id: "root.embr", items: [pageLink(.help), pageLink(.about)]),
        ]
    }

    private func accountCard() -> SettingsItem {
        switch authState {
        case let .authenticated(user):
            return SettingsItem(id: "account.card", title: user.displayName, keywords: [String(localized: "Account"), "Twitch"], kind: .profile(
                name: user.displayName,
                detail: String(localized: "Twitch Account · @\(user.login)"),
                avatar: avatar
            ) { [weak self] presenter in
                guard let self else { return }
                self.push(self.makePage(.account), from: presenter)
            })
        case .anonymous:
            return SettingsItem(id: "account.card", title: String(localized: "Log In with Twitch"), keywords: [String(localized: "Account"), "Twitch"], kind: .profile(
                name: String(localized: "Log In with Twitch"),
                detail: String(localized: "Follow channels, join chat and get live alerts."),
                avatar: nil
            ) { [weak self] presenter in
                self?.login(from: presenter)
            })
        }
    }

    private func supporterItem() -> SettingsItem {
        let supporter = SupporterStore.shared
        let title = supporter.isSupporter
            ? supporter.number.map { String(localized: "Founding Member #\($0)") } ?? String(localized: "Founding Member")
            : String(localized: "Make Embr Yours")
        let subtitle = supporter.isSupporter
            ? String(localized: "Your themes, icons, chat font and badge.")
            : String(localized: "Themes, app icons, chat fonts and a badge everyone sees.")
        return SettingsItem(
            id: "supporter", title: title, subtitle: subtitle,
            icon: SettingsIcon(symbol: "flame.fill", color: .systemOrange),
            keywords: [String(localized: "Themes"), String(localized: "App Icon")],
            kind: .link(value: nil) { [weak self] presenter in
                self?.push(SupporterViewController(placement: .settings), from: presenter)
            }
        )
    }

    private func studioItem() -> SettingsItem {
        SettingsItem(
            id: "studio", title: String(localized: "Embr Studio", comment: "Settings row"),
            subtitle: String(localized: "For streamers: your chat, alerts and ad breaks on one screen.", comment: "Settings row"),
            icon: SettingsIcon(symbol: "sparkles.tv.fill", color: StudioPalette.ember),
            keywords: [String(localized: "Streamer"), String(localized: "Ads"), String(localized: "Alerts"), "Studio Pro"],
            kind: .link(value: nil) { [weak self] presenter in
                self?.push(StudioSettingsViewController(), from: presenter)
            }
        )
    }

    /// The way into the Midgar portal, and under it the ways to write to me and to rate the app.
    private func midgarCards() -> SettingsItem {
        SettingsItem(id: "midgar", title: String(localized: "More Apps"), kind: .custom {
            let cards = UIStackView(arrangedSubviews: [MidgarEntryView(config: EmbrMidgar.shared.portalConfig), MidgarFeedbackView(appStoreID: AppStoreLinks.appID)])
            cards.axis = .vertical
            cards.spacing = 12
            cards.isLayoutMarginsRelativeArrangement = true
            cards.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)
            return cards
        })
    }

    /// The bug board on the Help page, where search finds it too.
    func bugBoardItem() -> SettingsItem {
        SettingsItem(
            id: "bugBoard", title: MidgarBugBoard.title,
            keywords: [String(localized: "Help"), "Marcus"],
            kind: .link(value: MidgarBugBoard.detail) { MidgarBugBoard.open(from: $0) }
        )
    }

    private func generalSections() -> [SettingsSection] {
        let settings = store.current
        let themes: [(String, Settings.ThemePreference)] = [
            (String(localized: "System"), .system), (String(localized: "Light"), .light), (String(localized: "Dark"), .dark),
        ]
        return [
            SettingsSection(id: "general.look", items: [
                SettingsItem(id: "theme", title: String(localized: "Theme"), keywords: [String(localized: "Dark"), String(localized: "Light")], kind: .menu(
                    value: themes.first { $0.1 == settings.theme }?.0 ?? "",
                    choices: themes.map { title, theme in
                        SettingsChoice(title: title, isSelected: theme == settings.theme) { [weak self] in self?.store.update { $0.theme = theme } }
                    }
                )),
            ]),
            SettingsSection(id: "general.behavior", footer: String(localized: "Web links open inside Embr, or in your browser when this is off."), items: [
                toggle("openLinksInApp", String(localized: "Open Links In App"), settings.openLinksInApp, keywords: ["Safari"]) { $0.openLinksInApp = $1 },
                toggle("haptics", String(localized: "Haptics"), settings.hapticsEnabled, keywords: [String(localized: "Vibration")]) { $0.hapticsEnabled = $1 },
            ]),
        ]
    }

    private static func title(for tab: Settings.StartTab) -> String {
        switch tab {
        case .following: String(localized: "Following")
        case .favorites: String(localized: "Favorites")
        case .top: String(localized: "Top")
        }
    }

    /// A switch row that writes one setting.
    private func toggle(_ id: String, _ title: String, _ isOn: Bool, keywords: [String] = [], set: @escaping (inout Settings, Bool) -> Void) -> SettingsItem {
        SettingsItem(id: id, title: title, keywords: keywords, kind: .toggle(isOn: isOn) { [weak self] on in
            self?.store.update { set(&$0, on) }
        })
    }

    private func homeSections() -> [SettingsSection] {
        let settings = store.current
        return [
            SettingsSection(id: "home.lists", footer: String(localized: "Choose where Embr opens, what the Top tab shows, and what it remembers."), items: [
                SettingsItem(id: "startTab", title: String(localized: "Open Embr On"), kind: .menu(
                    value: Self.title(for: settings.startTabPreference),
                    choices: Settings.StartTab.allCases.map { tab in
                        SettingsChoice(title: Self.title(for: tab), isSelected: tab == settings.startTabPreference) { [weak self] in self?.store.update { $0.startTab = tab } }
                    }
                )),
                toggle("showClipsTab", String(localized: "Show Clips Tab"), settings.showsClipsTabEnabled, keywords: [String(localized: "Clips"), String(localized: "Tab"), String(localized: "Sidebar")]) { $0.showClipsTab = $1 },
                toggle("showRecentlyWatched", String(localized: "Show Recently Watched"), settings.showsRecentlyWatchedEnabled) { $0.showsRecentlyWatched = $1 },
                toggle("favoritesOnlyTop", String(localized: "Only Favorites in Top"), settings.favoritesOnlyTopEnabled) { $0.favoritesOnlyTop = $1 },
            ]),
            SettingsSection(id: "home.history", items: [
                SettingsItem(id: "clearWatchHistory", title: String(localized: "Clear Recently Watched"), kind: .action(role: .destructive) { [weak self] presenter, _ in
                    self?.confirmClearWatchHistory(from: presenter)
                }),
            ]),
        ]
    }

    private func confirmClearWatchHistory(from presenter: UIViewController) {
        let alert = UIAlertController(
            title: String(localized: "Clear Recently Watched?"),
            message: String(localized: "This removes every channel from Recently Watched and forgets the categories Search suggests from them. Your favorites are not affected."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Clear"), style: .destructive) { _ in
            WatchHistoryStore.shared.clear()
            SearchTasteStore.shared.clearTaste()
            Haptics.notify(.success)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        presenter.present(alert, animated: true)
    }

    private func confirmForgetFullscreenSetups(from presenter: UIViewController) {
        let alert = UIAlertController(
            title: String(localized: "Forget Saved Layouts?"),
            message: String(localized: "Every channel goes back to the full screen layout chosen here."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Forget"), style: .destructive) { [weak self] _ in
            ChannelFullscreenMemory.shared.forgetAll()
            Haptics.notify(.success)
            self?.refresh.send()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        presenter.present(alert, animated: true)
    }

    private func chatSections() -> [SettingsSection] {
        let settings = store.current
        let providers: [EmoteProvider] = [.sevenTV, .betterTTV, .frankerFaceZ]
        return [
            SettingsSection(id: "chat.text", header: String(localized: "Text"), items: [
                SettingsItem(id: "messageScale", title: String(localized: "Message Scale"), keywords: [String(localized: "Size")], kind: .slider(
                    value: settings.messageScale, range: 0.75...1.5, step: 0.05, format: { TimesText.text($0, decimals: 2...2) }
                ) { [weak self] value in self?.store.update { $0.messageScale = value } }),
                SettingsItem(id: "fontSizeDelta", title: String(localized: "Font Size Adjustment"), keywords: [String(localized: "Size")], kind: .stepper(
                    value: Double(settings.fontSizeDelta), range: -4...8, step: 1, format: { $0 >= 0 ? "+\(Int($0))" : "\(Int($0))" }
                ) { [weak self] value in self?.store.update { $0.fontSizeDelta = Int(value.rounded()) } }),
            ]),
            SettingsSection(id: "chat.messages", header: String(localized: "Messages"), footer: Self.messagesFooter, items: [
                toggle("showTimestamps", String(localized: "Show Timestamps"), settings.showTimestamps) { $0.showTimestamps = $1 },
            ] + translateItems(settings) + [
                toggle("compactChat", String(localized: "Compact Chat"), settings.compactChat) { $0.compactChat = $1 },
                toggle("recentMessagesBackfill", String(localized: "Backfill Recent Messages"), settings.recentMessagesBackfill) { $0.recentMessagesBackfill = $1 },
                toggle("chatterLookups", String(localized: "Chatter Details"), settings.chatterLookupsEnabled) { $0.chatterLookups = $1 },
                toggle("supporterNameEffects", String(localized: "Founding Member Name Colors"), settings.supporterNameEffectsEnabled) { $0.supporterNameEffects = $1 },
                SettingsItem(id: "highlights", title: String(localized: "Highlights"), keywords: [String(localized: "Mentions")], kind: .link(value: Self.highlightSummary(settings)) { [weak self] presenter in
                    self?.push(HighlightsViewController(), from: presenter)
                }),
            ]),
            SettingsSection(id: "chat.tv", footer: String(localized: "A TV shows a stream some seconds later than your device. While one plays it, chat waits for the picture, so no message gives a moment away. Your own messages, mentions of you and replies to you still appear at once."), items: [
                toggle("chatMatchesTV", String(localized: "Match Chat to TV"), settings.chatMatchesTVEnabled, keywords: ["AirPlay", "Apple TV", String(localized: "Delay")]) { $0.chatMatchesTV = $1 ? nil : false },
            ]),
            SettingsSection(id: "chat.events", header: String(localized: "Polls and Predictions"), footer: String(localized: "A new poll or prediction opens over the chat for a few seconds and then folds into one line with the leader and the clock. Tap it to open it, swipe it up or sideways to hide it, and touch and hold it for its details."), items: [
                choiceItem("eventCards", String(localized: "New Polls and Predictions"), EventCardPolicy.Arrival.allCases, chosen: settings.eventCardArrival, title: \.title, keywords: [String(localized: "Poll"), String(localized: "Prediction")]) { settings, arrival in
                    settings.eventCards = arrival == .open ? nil : arrival.rawValue
                },
            ]),
            beamSection(settings),
            SettingsSection(id: "chat.emotes", header: String(localized: "Emotes"), items: [
                toggle("animateEmotes", String(localized: "Animate Emotes"), settings.animateEmotes) { $0.animateEmotes = $1 },
            ] + providers.map { provider in
                toggle("emotes.\(provider.displayName)", String(localized: "\(provider.displayName) Emotes"), settings.thirdPartyEmotesEnabled(provider)) { $0.showThirdPartyEmotes[provider] = $1 }
            }),
        ]
    }

    /// The beam along the foot of a stream's chat: on or off for everyone, and its sheet, where a Founding Member makes
    /// it their own and anyone can try a beam on.
    private func beamSection(_ settings: Settings) -> SettingsSection {
        let footer = String(localized: "A beam of light along the bottom of a stream's chat that flares with each message. Founding Member picks its form, colors and motion; anyone can try one on and wear it for one stream a day.")
        return SettingsSection(id: "chat.beam", header: String(localized: "Chat Beam"), footer: footer, items: [
            toggle("chatBeam", String(localized: "Chat Beam"), settings.chatBeamEnabled) { $0.chatBeam = $1 ? nil : false },
            SettingsItem(id: "chatBeam.customize", title: String(localized: "Customize Beam"), keywords: [String(localized: "Beam"), String(localized: "Founding Member")], kind: .link(value: settings.chatBeamEnabled ? ChatBeamStore.shared.startingBeam.title : String(localized: "Off")) { presenter in
                presenter.present(ChatBeamViewController.sheet(visit: nil, messages: [], catalog: EmoteCatalog(), from: presenter), animated: true)
            }),
        ])
    }

    /// Translate Chat, on devices whose Translation models can run it.
    private func translateItems(_ settings: Settings) -> [SettingsItem] {
        guard ChatTranslator.isSupported else { return [] }
        return [toggle("translateChat", String(localized: "Translate Chat"), settings.translateChatEnabled) { $0.translateChat = $1 }]
    }

    private static var messagesFooter: String {
        let backfill = [
            String(localized: "Backfill shows the messages sent just before you joined, loaded from recent-messages.robotty.de."),
            String(localized: "Chatter Details adds how long someone has followed and subscribed, from api.ivr.fi, and what they said here before, from logs.ivr.fi, when you open their card."),
        ].sentences
        guard ChatTranslator.isSupported else { return backfill }
        let translate = String(localized: "Translate Chat puts your language under messages written in another one, translated on your device, for every language you have downloaded in Settings › Apps › Translate.")
        return translate + "\n\n" + backfill
    }

    /// The Highlights row's value: how many words and people stand out besides mentions, or Off when nothing does.
    private static func highlightSummary(_ settings: Settings) -> String {
        let extra = settings.highlightWordList.count + settings.highlightUserList.count
        if extra > 0 { return extra.formatted() }
        return settings.highlightMentions ? String(localized: "Mentions") : String(localized: "Off")
    }

    private func videoSections() -> [SettingsSection] {
        let settings = store.current
        return [
            SettingsSection(id: "video.playback", footer: String(localized: "Background Audio keeps a stream playing when you leave Embr or lock your iPhone."), items: [
                toggle("backgroundAudio", String(localized: "Background Audio"), settings.backgroundAudio ?? true) { $0.backgroundAudio = $1 },
                toggle("keepScreenAwake", String(localized: "Keep Screen Awake"), settings.keepScreenAwake) { $0.keepScreenAwake = $1 },
            ]),
            SettingsSection(id: "video.floating", footer: String(localized: "How a stream plays on when you leave its page or Embr."), items: [
                floatingLink(settings),
            ]),
            SettingsSection(id: "video.latency", header: String(localized: "Live Latency"), footer: String(localized: "A Founding Member perk: plays live streams as little as 3 seconds behind the streamer instead of about 10, one quality at a time. Tap Experimental to read more."), items: [
                hyperLatencyItem(settings),
            ]),
        ]
    }

    private func floatingLink(_ settings: Settings) -> SettingsItem {
        var link = pageLink(.floating, value: settings.leavingStream.title)
        link.keywords = [String(localized: "Picture in Picture"), String(localized: "Chat Layout"), String(localized: "Chat")]
        return link
    }

    private func fullscreenSections() -> [SettingsSection] {
        let settings = store.current
        var layoutItems = [fullscreenChatItem(settings)]
        if UIDevice.current.userInterfaceIdiom == .pad {
            layoutItems.append(toggle(
                "opensStreamsFullscreen", String(localized: "Open Streams in Full Screen"), settings.opensStreamsFullscreenEnabled,
                keywords: [String(localized: "Full Screen")]
            ) { $0.opensStreamsFullscreen = $1 ? true : nil })
        }
        var memoryItems = [toggle(
            "remembersFullscreenPerChannel", String(localized: "Remember Per Channel"), settings.remembersFullscreenPerChannelEnabled,
            keywords: [String(localized: "Full Screen"), String(localized: "Chat Layout"), String(localized: "Overlay"), String(localized: "Channel")]
        ) { $0.remembersFullscreenPerChannel = $1 ? nil : false }]
        if settings.remembersFullscreenPerChannelEnabled, ChannelFullscreenMemory.shared.count > 0 {
            memoryItems.append(SettingsItem(id: "forgetFullscreenSetups", title: String(localized: "Forget Saved Layouts"), kind: .action(role: .destructive) { [weak self] presenter, _ in
                self?.confirmForgetFullscreenSetups(from: presenter)
            }))
        }
        let gestures = settings.fullscreenGestures
        let gestureCount = String(localized: "\(gestures.enabledCount) of \(FullscreenGestures.gestureCount)", comment: "How many full-screen gestures are on, as 9 of 11")
        return [
            SettingsSection(id: "fullscreen.gestures", footer: String(localized: "Double-tap, pinch, swipe and drag the picture, the chat card and its handle."), items: [
                pageLink(.gestures, value: gestures.enabledCount == FullscreenGestures.gestureCount ? String(localized: "All On") : gestureCount),
            ]),
            SettingsSection(id: "fullscreen.layout", footer: String(localized: "How chat and the picture share the screen when you watch full screen. Tap the chat layout button over the picture, or press and hold the chat button there, to change it as you watch."), items: layoutItems),
            SettingsSection(id: "fullscreen.memory", footer: String(localized: "Embr remembers the chat layout and Overlay options you pick while watching a channel full screen, and brings them back the next time you watch it. Channels you haven't set up use the layout above."), items: memoryItems),
            SettingsSection(id: "fullscreen.overlay", header: String(localized: "Overlay Chat"), footer: String(localized: "How the Overlay layout's chat card sits on the picture. With the message box hidden, press and hold the chat layout button and choose Send a Message to write."), items: [
                toggle(
                    "overlayChatHidden",
                    String(localized: "Hide Overlay Chat"),
                    settings.overlayChatHiddenEnabled,
                    keywords: [String(localized: "Overlay"), String(localized: "Full Screen")]
                ) { $0.overlayChatHidden = $1 ? true : nil },
                overlayOpacityItem(settings),
                choiceItem("overlayChatSide", String(localized: "Overlay Side"), OverlayChatEdge.allCases, chosen: settings.overlayChatEdge, title: \.title) { settings, edge in
                    settings.overlayChatSide = edge == .trailing ? nil : edge.rawValue
                },
                overlayWidthItem(settings),
                toggle("overlayChatComposer", String(localized: "Message Box"), settings.overlayChatComposerShown, keywords: [String(localized: "Overlay"), String(localized: "Chat")]) { $0.overlayChatComposer = $1 ? nil : false },
            ]),
            SettingsSection(id: "fullscreen.controls", header: String(localized: "Controls"), footer: String(localized: "How long the player's buttons stay over the picture after you last touch it."), items: [
                choiceItem("controlsHideDelay", String(localized: "Hide Controls After"), ControlsHideDelay.allCases, chosen: settings.controlsHideInterval, title: \.title) { settings, delay in
                    settings.controlsHideDelay = delay == .standard ? nil : delay.rawValue
                },
            ]),
        ]
    }

    /// A menu row that picks one of a setting's values.
    private func choiceItem<Value: Equatable>(
        _ id: String,
        _ title: String,
        _ values: [Value],
        chosen: Value,
        title name: KeyPath<Value, String>,
        keywords: [String] = [String(localized: "Full Screen")],
        set: @escaping (inout Settings, Value) -> Void
    ) -> SettingsItem {
        let store = store
        return SettingsItem(id: id, title: title, keywords: keywords, kind: .menu(
            value: chosen[keyPath: name],
            choices: values.map { value in
                SettingsChoice(title: value[keyPath: name], isSelected: value == chosen) {
                    store.update { set(&$0, value) }
                }
            }
        ))
    }

    /// Hyper Low Latency's row. It is a Founding Member perk: for anyone else the switch stays off and turning it on
    /// opens Founding Member instead.
    private func hyperLatencyItem(_ settings: Settings) -> SettingsItem {
        let store = store
        let member = SupporterStore.shared.isSupporter
        return SettingsItem(
            id: "hyperLowLatency",
            title: String(localized: "Hyper Low Latency"),
            subtitle: member ? nil : String(localized: "Comes with Founding Member"),
            keywords: [String(localized: "Latency"), String(localized: "Delay"), String(localized: "Experimental"), String(localized: "Founding Member")],
            badge: SettingsBadge(style: .experimental) { presenter in
                let info = HyperLatencyInfoViewController(store: store)
                SheetShape.prepare(info, from: presenter)
                presenter.present(info, animated: true)
            },
            kind: .toggle(isOn: member && settings.hyperLowLatencyEnabled) { [weak self] on in
                guard on, !SupporterStore.shared.isSupporter else {
                    store.update { $0.hyperLowLatency = on }
                    return
                }
                self?.offerFoundingMemberForHyper()
            }
        )
    }

    /// Puts the switch back and opens Founding Member, which Hyper Low Latency comes with.
    private func offerFoundingMemberForHyper() {
        refresh.send()
        guard let presenter = navigationController?.topViewController else { return }
        push(SupporterViewController(placement: .feature), from: presenter)
    }

    /// How full-screen video and chat share the window, with Automatic leaving it to the room the window has.
    private func fullscreenChatItem(_ settings: Settings) -> SettingsItem {
        let chosen = settings.fullscreenChat.flatMap(FullscreenChatLayout.init(rawValue:))
        let automatic = String(localized: "Automatic")
        let choices = [
            SettingsChoice(title: automatic, isSelected: chosen == nil) { [weak self] in
                self?.store.update { $0.fullscreenChat = nil }
            }
        ] + FullscreenChatLayout.allCases.map { layout in
            SettingsChoice(title: layout.title, isSelected: chosen == layout) { [weak self] in
                self?.store.update { $0.fullscreenChat = layout.rawValue }
            }
        }
        return SettingsItem(
            id: "fullscreenChat",
            title: String(localized: "Chat Layout"),
            keywords: [String(localized: "Full Screen"), String(localized: "Chat"), String(localized: "Picture in Picture")],
            kind: .menu(value: chosen?.title ?? automatic, choices: choices)
        )
    }

    /// How wide the Overlay card is: one of three presets, or the width the viewer last dragged it to.
    private func overlayWidthItem(_ settings: Settings) -> SettingsItem {
        let custom = settings.overlayChatWidthPoint != nil
        let chosen = settings.overlayChatSize
        let choices = OverlayChatSize.allCases.map { size in
            SettingsChoice(title: size.title, isSelected: !custom && chosen == size) { [weak self] in
                self?.store.update {
                    $0.overlayChatWidth = size == .standard ? nil : size.rawValue
                    $0.overlayChatWidthPoints = nil
                }
            }
        }
        return SettingsItem(
            id: "overlayChatWidth",
            title: String(localized: "Overlay Width"),
            keywords: [String(localized: "Overlay"), String(localized: "Full Screen"), String(localized: "Chat")],
            kind: .menu(value: custom ? String(localized: "Custom") : chosen.title, choices: choices)
        )
    }

    /// How much backdrop the Overlay chat card keeps: glass, a dark film at a chosen strength, or none.
    private func overlayOpacityItem(_ settings: Settings) -> SettingsItem {
        let chosen = settings.overlayChatBackdrop
        let choices = OverlayChatBackdrop.allCases.map { backdrop in
            SettingsChoice(title: backdrop.title, isSelected: chosen == backdrop) { [weak self] in
                self?.store.update { $0.overlayChatOpacity = backdrop.stored }
            }
        }
        return SettingsItem(
            id: "overlayChatOpacity",
            title: String(localized: "Overlay Opacity"),
            keywords: [String(localized: "Overlay"), String(localized: "Transparency"), String(localized: "Full Screen")],
            kind: .menu(value: chosen.title, choices: choices)
        )
    }

    private func safetySections() -> [SettingsSection] {
        let settings = store.current
        let muted = settings.mutedKeywordList.count
        return [
            SettingsSection(id: "safety.filter", footer: String(localized: "Hide objectionable messages, mute specific words, and manage users you've blocked. Blocked and reported users are hidden instantly and sent to the developer for review."), items: [
                toggle("filterObjectionableContent", String(localized: "Filter Objectionable Content"), settings.objectionableFilterEnabled) { $0.filterObjectionableContent = $1 },
                SettingsItem(id: "mutedKeywords", title: String(localized: "Muted Keywords"), kind: .link(
                    value: muted == 0 ? String(localized: "None") : (muted == 1 ? String(localized: "1 word") : String(localized: "\(muted) words"))
                ) { [weak self] presenter in self?.push(MutedKeywordsViewController(), from: presenter) }),
                SettingsItem(id: "blockedUsers", title: String(localized: "Blocked Users"), kind: .link(value: nil) { [weak self] presenter in
                    self?.push(BlockedUsersViewController(), from: presenter)
                }),
            ]),
            SettingsSection(id: "safety.moderation", header: String(localized: "Moderation"), footer: String(localized: "AutoMod's held messages, unban requests and the moderation log in the channels you moderate."), items: [
                SettingsItem(id: "moderatorTools", title: String(localized: "Moderator Tools"), keywords: ["AutoMod"], kind: .toggle(isOn: settings.moderatorToolsEnabled || enablingModeratorTools) { [weak self] on in
                    self?.setModeratorTools(on)
                }),
            ]),
        ]
    }

    /// Turns Moderator Tools on or off. Turning it on first asks Twitch for the moderator scopes when the viewer has
    /// not granted them, and leaves it off if they decline.
    private func setModeratorTools(_ on: Bool) {
        guard on else {
            enablingModeratorTools = false
            store.update { $0.moderatorTools = false }
            refresh.send()
            Task { await EventSubChatHub.shared.refreshModeration() }
            return
        }
        enablingModeratorTools = true
        Task { [weak self] in
            guard let self else { return }
            let user = await self.auth.currentUser()
            guard self.enablingModeratorTools else { return }
            if user?.hasModeratorScopes != true {
                do {
                    guard let anchor = self.navigationController?.view.window ?? self.view.window else { throw CancellationError() }
                    _ = try await self.auth.login(presentationAnchor: anchor, moderator: true)
                } catch {
                    MidgarLog.notice("moderator sign-in failed: \(error)", category: .auth)
                    self.enablingModeratorTools = false
                    self.refresh.send()
                    return
                }
            }
            guard self.enablingModeratorTools else { return }
            await ModerationAccess.shared.forget()
            guard self.enablingModeratorTools else { return }
            self.enablingModeratorTools = false
            self.store.update { $0.moderatorTools = true }
            Haptics.notify(.success)
            await EventSubChatHub.shared.refreshModeration()
        }
    }

    private func accountSections() -> [SettingsSection] {
        guard case let .authenticated(user) = authState else {
            return [SettingsSection(id: "account.signedOut", footer: String(localized: "Sign in with Twitch to follow channels and join chat."), items: [
                SettingsItem(id: "account.login", title: String(localized: "Log In with Twitch"), kind: .action(role: .accent) { [weak self] presenter, _ in
                    self?.login(from: presenter)
                }),
            ])]
        }
        return [
            SettingsSection(id: "account.info", items: [
                SettingsItem(id: "account.name", title: String(localized: "Name"), kind: .value(user.displayName)),
                SettingsItem(id: "account.login", title: String(localized: "Username"), kind: .value("@\(user.login)")),
            ]),
            SettingsSection(id: "account.session", items: [
                SettingsItem(id: "account.logout", title: String(localized: "Log Out"), kind: .action(role: .destructive) { [weak self] presenter, source in
                    self?.confirmLogout(from: presenter, source: source)
                }),
            ]),
            SettingsSection(id: "account.delete", footer: String(localized: "Signs you out, revokes Embr's access to your Twitch account and erases everything Embr keeps on this device."), items: [
                SettingsItem(id: "account.deleteAccount", title: String(localized: "Delete Account"), kind: .action(role: .destructive) { [weak self] presenter, _ in
                    self?.confirmDeleteAccount(from: presenter)
                }),
            ]),
        ]
    }

    /// The account card's picture: the viewer's Twitch avatar, looked up once per signed-in viewer and again on the
    /// next visit when the lookup failed.
    private func loadAvatar() {
        guard case let .authenticated(user) = authState else {
            avatar = nil
            avatarUserID = nil
            return
        }
        guard avatarUserID != user.id else { return }
        avatarUserID = user.id
        avatar = nil
        let scale = traitCollection.displayScale
        Task { [weak self] in
            let url = try? await AppContainer.shared.api.users(ids: [user.id]).first?.profileImageURL
            let image = if let url { await ImageLoader.shared.avatarImage(for: url, side: 60, scale: scale) } else { UIImage?.none }
            guard let self, self.avatarUserID == user.id else { return }
            guard let image else {
                self.avatarUserID = nil
                return
            }
            self.avatar = image
            self.refresh.send()
        }
    }

    private func login(from presenter: UIViewController) {
        guard let anchor = presenter.view.window else { return }
        Task { [weak self, weak presenter] in
            guard let self else { return }
            do {
                _ = try await self.auth.login(presentationAnchor: anchor)
                guard let presenter else { return }
                LiveAlertsPrompt.offerAfterSignIn(from: presenter)
            } catch {
                MidgarLog.notice("login failed: \(error)", category: .auth)
            }
        }
    }

    private func confirmLogout(from presenter: UIViewController, source: UIView?) {
        let alert = UIAlertController(title: String(localized: "Log Out?"), message: String(localized: "You'll return to browsing as a guest."), preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Log Out"), style: .destructive) { [weak self, weak presenter] _ in
            guard let self else { return }
            Task { await self.auth.logout() }
            presenter?.navigationController?.popToRootViewController(animated: true)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = alert.popoverPresentationController {
            popover.sourceView = source ?? presenter.view
            popover.sourceRect = (source ?? presenter.view).bounds
        }
        presenter.present(alert, animated: true)
    }

    private func confirmDeleteAccount(from presenter: UIViewController) {
        let alert = UIAlertController(
            title: String(localized: "Delete Account?"),
            message: String(localized: "This signs you out and revokes Embr's access to your Twitch account. Your favorites, settings, watch history and caches on this device are erased, and Embr returns to first launch. This can't be undone."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Delete Account"), style: .destructive) { [weak self, weak presenter] _ in
            guard let presenter else { return }
            self?.performAccountDeletion(from: presenter)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        presenter.present(alert, animated: true)
    }

    /// Deletes the account with Settings held in place, so neither Back nor a swipe can leave the page mid-request,
    /// then restarts at first launch or explains the failure on whatever Settings shows.
    private func performAccountDeletion(from presenter: UIViewController) {
        let window = presenter.view.window
        let navigation = presenter.navigationController
        navigation?.view.isUserInteractionEnabled = false
        navigation?.isModalInPresentation = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.auth.deleteAccount()
                navigation?.view.isUserInteractionEnabled = true
                navigation?.isModalInPresentation = false
                (window?.windowScene?.delegate as? SceneDelegate)?.restartToFirstRun()
            } catch {
                MidgarLog.notice("account deletion failed: \(error)", category: .auth)
                navigation?.view.isUserInteractionEnabled = true
                navigation?.isModalInPresentation = false
                let host = navigation?.topViewController ?? presenter
                let alert = UIAlertController(
                    title: String(localized: "Couldn't Delete Account"),
                    message: String(localized: "Embr couldn't reach Twitch to revoke its access. Check your connection and try again. Nothing on this device was erased."),
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                host.present(alert, animated: true)
            }
        }
    }

    /// Every setting on every page, each opening its page and flashing its row; the root's own rows open in place.
    private func allSearchEntries() -> [SearchEntry] {
        var entries: [SearchEntry] = []
        for section in rootSections() {
            for item in section.items where Self.isSearchable(item) {
                entries.append(SearchEntry(item: item, path: String(localized: "Settings")) { [weak self] presenter in
                    self?.openRootItem(item, from: presenter)
                })
            }
        }
        for page in Page.allCases where page != .account || authState != .anonymous {
            for section in sections(for: page) {
                for item in section.items where Self.isSearchable(item) {
                    var shown = item
                    if shown.icon == nil { shown.icon = page.icon }
                    entries.append(SearchEntry(item: shown, path: page.title) { [weak self] presenter in
                        guard let self else { return }
                        let controller = self.makePage(page)
                        controller.highlight(item.id)
                        presenter.navigationController?.pushViewController(controller, animated: true)
                    })
                }
            }
        }
        return entries
    }

    private static func isSearchable(_ item: SettingsItem) -> Bool {
        switch item.kind {
        case .custom: false
        default: true
        }
    }

    private func openRootItem(_ item: SettingsItem, from presenter: UIViewController) {
        switch item.kind {
        case .link(_, let open), .profile(_, _, _, let open): open(presenter)
        default: break
        }
    }
}
