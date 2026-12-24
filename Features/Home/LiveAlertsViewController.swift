import UIKit
import Combine
import UserNotifications
import EmbrCore
import MidgarCore

/// Activity, the viewer's side of Twitch between streams (D66): a ribbon when Twitch itself is in trouble, whispers,
/// what is coming up (favorites' scheduled streams with a bell, games the viewer's channels play coming out), who is
/// still on from what they missed, then two weeks of what happened day by day: who went live, record audiences,
/// highlights and uploads, clips taking off, new emotes and games released. A tap opens what it is about; a swipe
/// clears an item or mutes the channel; the menu picks who to hear about.
@MainActor
final class LiveAlertsViewController: UIViewController {
    private enum Section: Hashable {
        case twitch
        case status
        case whispers
        case comingUp
        case live
        case day(Date)
    }

    private enum Item: Hashable {
        case twitch
        case status
        case whisperPrompt
        case whisper(String)
        case comingUp(String)
        case alert(String)
    }

    private static let whisperPromptHiddenKey = "embr.whispers.promptHidden"
    /// How far in from the page's sides its banner, its cards and its headings begin.
    private static let edge: CGFloat = 16

    private let center: LiveAlertCenter
    private let radar: ActivityRadarCenter
    private let whispers: WhisperCenter
    private let api: TwitchAPIProviding
    private var comingUpByID: [String: ComingUp] = [:]
    private var threadsByID: [String: WhisperThread] = [:]
    private var isSignedIn = false
    private var pendingWhisper: String?
    private var collection: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let emptyLabel = UILabel()
    private var cancellables = Set<AnyCancellable>()
    private var sections: [(Section, [LiveAlert])] = []
    private var alertsByID: [String: LiveAlert] = [:]
    private var shownUnread: Set<String> = []
    private var avatars: [String: URL] = [:]
    private var askedAvatars = Set<String>()
    private var notificationStatus: UNAuthorizationStatus = .authorized
    private var now = Date()

    init(center: LiveAlertCenter = .shared, radar: ActivityRadarCenter = .shared, whispers: WhisperCenter = .shared, api: TwitchAPIProviding = TwitchAPIClient.shared) {
        self.center = center
        self.radar = radar
        self.whispers = whispers
        self.api = api
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Activity", comment: "The viewer's activity page title: live alerts, whispers, schedules and channel news")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setUpCollection()
        setUpEmpty()
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: makeMenu())
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Alert Options", comment: "Live alerts menu, VoiceOver")
        shownUnread = center.unread
        center.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        FollowedLiveService.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        radar.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        whispers.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.readNotificationStatus() }
            .store(in: &cancellables)
        render()
        readNotificationStatus()
        if !center.isLoaded { Task { await center.load() } }
        Task {
            isSignedIn = await AppContainer.shared.auth.currentUser() != nil
            await whispers.connectIfAllowed()
            render()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("live_alerts")
        FollowedLiveService.shared.refreshNow()
        Task {
            await radar.refreshStatus()
            await radar.sweepIfDue()
        }
        #if DEBUG
        if let offset = ScreenshotRouter.option("Scroll").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let collection = self?.collection else { return }
                collection.setContentOffset(CGPoint(x: 0, y: offset - collection.adjustedContentInset.top), animated: false)
            }
        }
        if ScreenshotRouter.option("Whisper") == "1", let first = whispers.threads.first {
            openWhisper(partnerID: first.id)
        }
        #endif
        if let partnerID = pendingWhisper {
            pendingWhisper = nil
            openWhisper(partnerID: partnerID)
        }
    }

    /// Opens a whisper conversation, once the page is on screen.
    func openWhisper(partnerID: String) {
        guard view.window != nil else {
            pendingWhisper = partnerID
            return
        }
        guard let partner = whispers.threads.first(where: { $0.id == partnerID })?.partner else { return }
        let thread = WhisperThreadViewController(partner: partner)
        thread.onOpenChannel = { [weak self] channel in
            self?.navigationController?.pushViewController(ChannelViewController(channel: channel), animated: true)
        }
        let navigation = UINavigationController(rootViewController: thread)
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        center.markAllRead()
        shownUnread = []
    }

    private func setUpCollection() {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            let section = self?.dataSource?.sectionIdentifier(for: index)
            if section == .comingUp || (section == .whispers && self?.whispersAreCards == true) {
                return Self.cardRow(width: section == .comingUp ? 264 : 236, height: section == .comingUp ? 152 : 104)
            }
            var list = UICollectionLayoutListConfiguration(appearance: .plain)
            list.backgroundColor = .clear
            list.showsSeparators = false
            let isStatus = section == .status || section == .twitch || section == .whispers
            list.headerMode = isStatus ? .none : .supplementary
            list.headerTopPadding = 0
            list.trailingSwipeActionsConfigurationProvider = { [weak self] path in self?.trailingSwipe(at: path) }
            let rows = NSCollectionLayoutSection.list(using: list, layoutEnvironment: environment)
            rows.contentInsetsReference = .safeArea
            return rows
        }
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collection)
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: view.topAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        let alertCell = UICollectionView.CellRegistration<LiveAlertCell, String> { [weak self] cell, _, id in
            guard let self, let alert = self.alertsByID[id] else { return }
            cell.configure(alert, unread: self.shownUnread.contains(id), live: self.liveStream(for: alert), avatarURL: self.avatars[alert.channelID], now: self.now)
        }
        let comingUpCell = UICollectionView.CellRegistration<ComingUpCell, String> { [weak self] cell, _, id in
            guard let self, let item = self.comingUpByID[id] else { return }
            var avatar: URL?
            if case .stream(let upcoming) = item { avatar = self.avatars[upcoming.channel.id] }
            let reminded: Bool = if case .stream(let upcoming) = item { self.radar.hasReminder(upcoming.id) } else { false }
            cell.configure(item, avatarURL: avatar, reminded: reminded, now: self.now)
            cell.onRemind = { [weak self] in self?.toggleReminder(id) }
        }
        let whisperCell = UICollectionView.CellRegistration<WhisperCardCell, String> { [weak self] cell, _, id in
            guard let self, let thread = self.threadsByID[id] else { return }
            cell.configure(thread, avatarURL: self.avatars[thread.partner.id], now: self.now)
        }
        let statusCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            cell.contentConfiguration = switch item {
            case .twitch: self.twitchContent()
            case .whisperPrompt: self.whisperPromptContent()
            default: self.statusContent()
            }
            var background = UIBackgroundConfiguration.listCell()
            background.backgroundColor = item == .twitch ? NoticePalette.caution.card : Theme.surface
            background.cornerRadius = 14
            background.backgroundInsets = NSDirectionalEdgeInsets(top: 6, leading: Self.edge, bottom: 6, trailing: Self.edge)
            cell.backgroundConfiguration = background
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collection) { collection, path, item in
            switch item {
            case .status, .twitch, .whisperPrompt: collection.dequeueConfiguredReusableCell(using: statusCell, for: path, item: item)
            case .alert(let id): collection.dequeueConfiguredReusableCell(using: alertCell, for: path, item: id)
            case .comingUp(let id): collection.dequeueConfiguredReusableCell(using: comingUpCell, for: path, item: id)
            case .whisper(let id): collection.dequeueConfiguredReusableCell(using: whisperCell, for: path, item: id)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, path in
            guard let self, let section = self.dataSource.sectionIdentifier(for: path.section) else { return }
            var content = UIListContentConfiguration.header()
            content.text = self.headerTitle(section)
            content.textProperties.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 17, weight: .bold))
            content.textProperties.color = Theme.primaryText
            content.textProperties.transform = .none
            content.axesPreservingSuperviewLayoutMargins = .vertical
            content.directionalLayoutMargins.leading = section == .whispers || section == .comingUp ? 0 : Self.edge
            if case .live = section {
                content.image = UIImage(systemName: "circle.fill")
                content.imageProperties.tintColor = Theme.liveDot
                content.imageProperties.maximumSize = CGSize(width: 9, height: 9)
                content.imageProperties.reservedLayoutSize = CGSize(width: 9, height: 0)
                content.imageToTextPadding = 6
            }
            view.contentConfiguration = content
            var background = UIBackgroundConfiguration.clear()
            background.backgroundColor = Theme.background
            view.backgroundConfiguration = background
        }
        dataSource.supplementaryViewProvider = { collection, _, path in
            collection.dequeueConfiguredReusableSupplementary(using: header, for: path)
        }
    }

    private func setUpEmpty() {
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16))
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor, constant: -24),
        ])
    }

    private func render() {
        now = Date()
        let alerts = center.alerts
        alertsByID = Dictionary(alerts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var stillLive: [LiveAlert] = []
        var livePlaced = Set<String>()
        var rest: [LiveAlert] = []
        for alert in alerts {
            if liveStream(for: alert) != nil, livePlaced.insert(alert.channelID).inserted {
                stillLive.append(alert)
            } else {
                rest.append(alert)
            }
        }
        let calendar = Calendar.current
        let days = Dictionary(grouping: rest) { calendar.startOfDay(for: $0.at) }
        sections = (stillLive.isEmpty ? [] : [(.live, stillLive)])
            + days.keys.sorted(by: >).map { (Section.day($0), days[$0] ?? []) }

        let threads = whispers.threads
        threadsByID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let comingUp = radar.comingUp(now: now)
        comingUpByID = Dictionary(comingUp.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if radar.status?.isTroubled == true {
            snapshot.appendSections([.twitch])
            snapshot.appendItems([.twitch], toSection: .twitch)
        }
        if showsStatus {
            snapshot.appendSections([.status])
            snapshot.appendItems([.status], toSection: .status)
        }
        if whispersAreCards {
            snapshot.appendSections([.whispers])
            snapshot.appendItems(threads.map { .whisper($0.id) }, toSection: .whispers)
        } else if showsWhisperPrompt {
            snapshot.appendSections([.whispers])
            snapshot.appendItems([.whisperPrompt], toSection: .whispers)
        }
        if !comingUp.isEmpty {
            snapshot.appendSections([.comingUp])
            snapshot.appendItems(comingUp.map { .comingUp($0.id) }, toSection: .comingUp)
        }
        for (section, items) in sections {
            snapshot.appendSections([section])
            snapshot.appendItems(items.map { .alert($0.id) }, toSection: section)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !UIAccessibility.isReduceMotionEnabled)
        emptyLabel.isHidden = !alerts.isEmpty || !center.isLoaded || !comingUp.isEmpty || !threads.isEmpty
        emptyLabel.text = String(localized: "When a channel you follow goes live, it shows up here, and on your lock screen if you like.", comment: "Live alerts inbox, empty")
        var channelIDs = alerts.filter { $0.kind != .release }.map(\.channelID)
        channelIDs += threads.map(\.partner.id)
        for item in comingUp { if case .stream(let upcoming) = item { channelIDs.append(upcoming.channel.id) } }
        lookUpAvatars(channelIDs)
    }

    private func liveStream(for alert: LiveAlert) -> LiveStream? {
        #if DEBUG
        if let posed = center.posedLive.first(where: { $0.id == alert.streamID }) { return posed }
        #endif
        return FollowedLiveService.shared.liveStreams.first { $0.id == alert.streamID }
    }

    private func headerTitle(_ section: Section) -> String {
        switch section {
        case .status, .twitch: return ""
        case .whispers: return String(localized: "Whispers", comment: "Activity, the section of whisper conversations")
        case .comingUp: return String(localized: "Coming Up", comment: "Activity, scheduled streams and game releases ahead")
        case .live: return String(localized: "Still Live", comment: "Live alerts inbox, the streams from alerts that are still on")
        case .day(let day):
            let calendar = Calendar.current
            if calendar.isDateInToday(day) { return String(localized: "Today", comment: "Live alerts inbox section") }
            if calendar.isDateInYesterday(day) { return String(localized: "Yesterday", comment: "Live alerts inbox section") }
            return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().atLineStart)
        }
    }

    private var showsStatus: Bool {
        center.mode == .off || notificationStatus == .denied || notificationStatus == .notDetermined || nothingPicked
    }

    /// Every channel is quiet until picked, so a viewer who has picked none is told how to hear one.
    private var nothingPicked: Bool {
        center.mode == .picked && center.pickedCount == 0
    }

    private func showChannelPicker() {
        navigationController?.pushViewController(LiveAlertChannelsViewController(), animated: true)
    }

    private var whispersAreCards: Bool { whispers.isGranted && !whispers.whispers.isEmpty }

    private var showsWhisperPrompt: Bool {
        isSignedIn && !UserDefaults.standard.bool(forKey: Self.whisperPromptHiddenKey) && (!whispers.isGranted || whispers.whispers.isEmpty)
    }

    /// A row of cards that scrolls sideways under its own header.
    private static func cardRow(width: CGFloat, height: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(height))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = 10
        section.contentInsetsReference = .safeArea
        section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: edge, bottom: 12, trailing: edge)
        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36)),
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
        section.boundarySupplementaryItems = [header]
        return section
    }

    private func twitchContent() -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell()
        content.image = UIImage(systemName: "exclamationmark.triangle.fill")
        content.imageProperties.tintColor = NoticePalette.caution.color
        content.textProperties.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.numberOfLines = 0
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: Self.edge + 14, bottom: 14, trailing: Self.edge + 14)
        content.text = String(localized: "Twitch is having trouble", comment: "Activity, Twitch's status page reports a problem")
        let parts = radar.status?.troubled.map(\.name) ?? []
        let incident = radar.status?.incidents.first { $0.status != "resolved" && $0.status != "postmortem" }?.name
        content.secondaryText = [parts.isEmpty ? nil : ListFormatter.localizedString(byJoining: parts), incident]
            .compactMap { $0 }
            .dotted
        return content
    }

    private func whisperPromptContent() -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell()
        content.image = UIImage(systemName: "bubble.left.and.text.bubble.right.fill")
        content.imageProperties.tintColor = Theme.accent
        content.textProperties.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.numberOfLines = 0
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: Self.edge + 14, bottom: 16, trailing: Self.edge + 14)
        if whispers.isGranted {
            content.text = String(localized: "Whispers land here", comment: "Activity, whispers allowed but none yet")
            content.secondaryText = String(localized: "Whispers that arrive while Embr is open show up here and as a banner, and you can answer them.", comment: "Activity, whispers allowed but none yet")
        } else {
            content.text = String(localized: "Read your whispers here", comment: "Activity, the card that asks to read whispers")
            content.secondaryText = String(localized: "Tap to let Embr show whispers as they arrive and answer them, without leaving the stream.", comment: "Activity, the card that asks to read whispers")
        }
        return content
    }

    private func askForWhispers() {
        guard !whispers.isGranted, let anchor = view.window else { return }
        Task {
            let current = await AppContainer.shared.auth.currentUser()?.scopes ?? []
            let wanted = Array(Set(current).union([WhisperCenter.scope])).sorted()
            do {
                _ = try await AuthService.shared.login(presentationAnchor: anchor, scopes: wanted)
                MidgarLog.info("whispers granted", category: .auth)
                await whispers.connectIfAllowed()
            } catch {
                MidgarLog.notice("whisper sign-in failed: \(error)", category: .auth)
            }
            render()
        }
    }

    private func toggleReminder(_ id: String) {
        guard case .stream(let upcoming)? = comingUpByID[id] else { return }
        Task {
            let on = await radar.toggleReminder(upcoming)
            if on { Haptics.notify(.success) } else { Haptics.selection() }
            var snapshot = dataSource.snapshot()
            if snapshot.indexOfItem(.comingUp(id)) != nil {
                snapshot.reconfigureItems([.comingUp(id)])
                await dataSource.apply(snapshot, animatingDifferences: false)
            }
            UIAccessibility.post(notification: .announcement, argument: on
                ? String(localized: "Reminder on", comment: "Activity, VoiceOver for the bell on a scheduled stream that will notify")
                : String(localized: "Reminder off", comment: "Activity, VoiceOver after turning a stream reminder off"))
        }
    }

    private func statusContent() -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell()
        content.image = UIImage(systemName: center.mode == .off ? "bell.slash.fill" : "bell.badge.fill")
        content.imageProperties.tintColor = Theme.accent
        content.textProperties.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.numberOfLines = 0
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: Self.edge + 14, bottom: 16, trailing: Self.edge + 14)
        if center.mode != .off, nothingPicked, notificationStatus != .denied {
            content.image = UIImage(systemName: "bell.badge.fill")
            content.text = String(localized: "Pick the channels you want to hear from", comment: "Live alerts inbox banner when no channel is picked")
            content.secondaryText = String(localized: "Every channel is quiet until you pick it. Tap to choose, or press and hold any channel and choose Notify Me When Live.", comment: "Live alerts inbox banner when no channel is picked")
        } else if center.mode == .off {
            content.text = String(localized: "Live alerts are off", comment: "Live alerts inbox banner")
            content.secondaryText = String(localized: "Tap to hear when channels you follow go live.", comment: "Live alerts inbox banner")
        } else {
            content.text = String(localized: "Get these on your lock screen", comment: "Live alerts inbox banner when notifications are off")
            content.secondaryText = notificationStatus == .denied
                ? String(localized: "Notifications are off for Embr. Tap to turn them on in Settings.", comment: "Live alerts inbox banner")
                : String(localized: "Tap to let Embr tell you when a channel you follow goes live, with the stream's picture.", comment: "Live alerts inbox banner")
        }
        return content
    }

    private func readNotificationStatus() {
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard status != self.notificationStatus else { return }
            self.notificationStatus = status
            self.render()
        }
    }

    private func statusTapped() {
        if center.mode == .off {
            center.mode = .picked
            if center.pickedCount == 0 { showChannelPicker() }
            return
        }
        if nothingPicked, notificationStatus != .denied {
            showChannelPicker()
            return
        }
        switch notificationStatus {
        case .notDetermined:
            Task {
                let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: LiveAlertCenter.authorizationOptions)) ?? false
                MidgarLog.info("live alerts authorization from the inbox granted=\(granted)", category: .app)
                self.readNotificationStatus()
            }
        default:
            guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
            UIApplication.shared.open(url)
        }
    }

    private func lookUpAvatars(_ channelIDs: [String]) {
        let wanted = Set(channelIDs.filter { !$0.isEmpty }).subtracting(askedAvatars)
        guard !wanted.isEmpty else { return }
        askedAvatars.formUnion(wanted)
        Task {
            for chunk in Array(wanted).chunked(into: 100) {
                guard let users = try? await api.users(ids: chunk) else { continue }
                for user in users { if let url = user.profileImageURL { avatars[user.id] = url } }
            }
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { item in
                switch item {
                case .alert(let id): alertsByID[id].map { wanted.contains($0.channelID) } ?? false
                case .whisper(let id): wanted.contains(id)
                case .comingUp(let id): if case .stream(let upcoming)? = comingUpByID[id] { wanted.contains(upcoming.channel.id) } else { false }
                default: false
                }
            })
            await dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    private func makeMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.menuItems() ?? [])
        }])
    }

    private func menuItems() -> [UIMenuElement] {
        let modes: [(LiveAlertMode, String, String)] = [
            (.picked, String(localized: "Channels I Pick", comment: "Live alerts mode, the default: only channels the viewer turned on"), "bell.badge"),
            (.favorites, String(localized: "Favorites and Channels I Pick", comment: "Live alerts mode"), "star"),
            (.everyone, String(localized: "Everyone I Follow", comment: "Live alerts mode"), "bell"),
            (.off, String(localized: "Off", comment: "Live alerts mode"), "bell.slash"),
        ]
        let pick = UIMenu(title: String(localized: "Notify Me About", comment: "Live alerts menu"), options: .displayInline, children: modes.map { mode, title, symbol in
            UIAction(title: title, image: UIImage(systemName: symbol), state: center.mode == mode ? .on : .off) { [weak self] _ in
                self?.center.mode = mode
            }
        })
        let choose = UIAction(title: String(localized: "Choose Channels…", comment: "Live alerts menu, opens the list of followed channels with a bell on each"), image: UIImage(systemName: "checklist")) { [weak self] _ in
            self?.showChannelPicker()
        }
        var items: [UIMenuElement] = [choose, pick]
        if !center.alerts.isEmpty {
            items.append(UIAction(title: String(localized: "Clear All", comment: "Live alerts menu"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                self.center.delete(self.center.alerts.map(\.id))
            })
        }
        return items
    }

    private func trailingSwipe(at path: IndexPath) -> UISwipeActionsConfiguration? {
        if dataSource.itemIdentifier(for: path) == .whisperPrompt {
            let hide = UIContextualAction(style: .normal, title: String(localized: "Hide", comment: "Activity, swipe to hide the whisper card")) { [weak self] _, _, done in
                UserDefaults.standard.set(true, forKey: Self.whisperPromptHiddenKey)
                self?.render()
                done(true)
            }
            return UISwipeActionsConfiguration(actions: [hide])
        }
        guard case .alert(let id)? = dataSource.itemIdentifier(for: path), let alert = alertsByID[id], alert.kind != .release else { return nil }
        let delete = UIContextualAction(style: .destructive, title: String(localized: "Clear", comment: "Live alerts swipe")) { [weak self] _, _, done in
            self?.center.delete([id])
            done(true)
        }
        delete.image = UIImage(systemName: "trash")
        let alerting = center.isAlerting(alert.channelID)
        let mute = UIContextualAction(style: .normal, title: alerting
            ? String(localized: "Mute", comment: "Live alerts swipe")
            : String(localized: "Notify", comment: "Live alerts swipe, turn on alerts for this channel")
        ) { [weak self] _, _, done in
            self?.center.setAlerting(alert.channelID, !alerting)
            Haptics.selection()
            done(true)
        }
        mute.image = UIImage(systemName: alerting ? "bell.slash" : "bell.badge")
        mute.backgroundColor = NoticePalette.tile
        return UISwipeActionsConfiguration(actions: [delete, mute])
    }

    #if DEBUG
    /// Poses the inbox from the demo's channels for a screenshot.
    static func poseForScreenshot(live: [LiveStream], now: Date = Date()) {
        let minutes: [Double] = [4, 26, 52, 95, 180, 300, 1_500, 1_620, 2_900]
        var alerts: [LiveAlert] = []
        for (index, stream) in live.prefix(minutes.count).enumerated() {
            let at = now.addingTimeInterval(-minutes[index] * 60)
            let kind: LiveAlert.Kind = index == 2 ? .category : .live
            alerts.append(LiveAlert(
                id: "posed-\(index)",
                kind: kind,
                channelID: index < 4 ? stream.userID : "posed-\(stream.userID)",
                login: stream.userLogin,
                name: stream.userName,
                streamID: index < 4 ? stream.id : "ended-\(index)",
                title: stream.title,
                gameName: stream.gameName,
                previousGameName: kind == .category ? "Just Chatting" : "",
                startedAt: at,
                at: at,
                viewerCount: stream.viewerCount,
                thumbnailURLTemplate: stream.thumbnailURLTemplate
            ))
        }
        alerts += posedNews(live, now: now)
        alerts.sort { $0.at > $1.at }
        LiveAlertCenter.shared.poseForScreenshot(alerts, unread: 4, live: Array(live.prefix(4)))
        posePlans(live, now: now)
    }

    /// A record audience, a highlight, a clip taking off, new emotes and a game out today, from the demo's channels.
    private static func posedNews(_ live: [LiveStream], now: Date) -> [LiveAlert] {
        guard live.count >= 9 else { return [] }
        func channel(_ stream: LiveStream) -> (String, String, String) { (stream.userID, stream.userLogin, stream.userName) }
        func picture(_ stream: LiveStream) -> String { stream.thumbnailURLTemplate.replacingOccurrences(of: "{width}", with: "320").replacingOccurrences(of: "{height}", with: "180") }
        let record = live[1]
        let highlight = live[4]
        let clip = live[5]
        let emotes = live[0]
        let host = DemoWorld.host
        return [
            LiveAlert(id: "posed-record", kind: .record, channelID: record.userID, login: record.userLogin, name: record.userName, streamID: record.id, title: record.title, gameName: record.gameName, startedAt: record.startedAt, at: now.addingTimeInterval(-11 * 60), viewerCount: record.viewerCount, thumbnailURLTemplate: record.thumbnailURLTemplate, extra: LiveAlert.Extra(count: Int(Double(record.viewerCount) * 0.71))),
            LiveAlert(id: "posed-clip", kind: .clip, channelID: clip.userID, login: clip.userLogin, name: clip.userName, streamID: "", title: String(localized: "the timing on this is unreal", comment: "Demo clip title in the Activity screenshot"), gameName: "nightjar", startedAt: now.addingTimeInterval(-40 * 60), at: now.addingTimeInterval(-40 * 60), viewerCount: 18_400, thumbnailURLTemplate: "", extra: LiveAlert.Extra(itemID: "posed", imageURLs: [picture(clip)], count: 18_400)),
            LiveAlert(id: "posed-emotes", kind: .emotes, channelID: emotes.userID, login: emotes.userLogin, name: emotes.userName, streamID: "", title: "", gameName: "sevenTV,betterTTV", startedAt: now.addingTimeInterval(-70 * 60), at: now.addingTimeInterval(-70 * 60), viewerCount: 0, thumbnailURLTemplate: "", extra: LiveAlert.Extra(imageURLs: ["frogvibe", "catbop", "duckdance", "teatime", "bonk"].map { "https://\(host)/emote/\($0)/2" }, count: 5)),
            LiveAlert(id: "posed-video", kind: .video, channelID: highlight.userID, login: highlight.userLogin, name: highlight.userName, streamID: "", title: highlight.title, gameName: "highlight", startedAt: now.addingTimeInterval(-200 * 60), at: now.addingTimeInterval(-200 * 60), viewerCount: 2_310, thumbnailURLTemplate: "", extra: LiveAlert.Extra(itemID: "posed", imageURLs: [picture(highlight)], count: 1_284)),
            LiveAlert(id: "posed-release", kind: .release, channelID: "", login: "", name: live[6].gameName, streamID: "", title: live[6].gameName, gameName: "", startedAt: Calendar.current.startOfDay(for: now), at: Calendar.current.startOfDay(for: now).addingTimeInterval(1), viewerCount: 0, thumbnailURLTemplate: "", extra: LiveAlert.Extra(itemID: "posed", imageURLs: [DemoWorld.boxArtTemplate(gameID: live[6].gameID).replacingOccurrences(of: "{width}", with: "264").replacingOccurrences(of: "{height}", with: "352")], count: 4)),
        ]
    }

    /// Coming Up, whispers and, with `SHOT_TWITCHDOWN=1`, Twitch's status in trouble.
    private static func posePlans(_ live: [LiveStream], now: Date) {
        guard live.count >= 12 else { return }
        func activity(_ stream: LiveStream) -> ActivityChannel { ActivityChannel(id: stream.userID, login: stream.userLogin, name: stream.userName) }
        let upcoming = [
            ActivityRadar.Upcoming(id: "posed-u1", channel: activity(live[7]), title: live[7].title, category: live[7].gameName, start: now.addingTimeInterval(95 * 60), end: nil, isCanceled: false),
            ActivityRadar.Upcoming(id: "posed-u2", channel: activity(live[8]), title: live[8].title, category: live[8].gameName, start: now.addingTimeInterval(5 * 3_600), end: nil, isCanceled: false),
            ActivityRadar.Upcoming(id: "posed-u3", channel: activity(live[9]), title: live[9].title, category: live[9].gameName, start: now.addingTimeInterval(22 * 3_600), end: nil, isCanceled: true),
        ]
        let release = ActivityRadar.Release(id: 1, name: live[10].gameName, parentName: "", coverURL: DemoWorld.boxArtTemplate(gameID: live[10].gameID).replacingOccurrences(of: "{width}", with: "264").replacingOccurrences(of: "{height}", with: "352"), date: now.addingTimeInterval(3 * 86_400), channels: 6)
        let down = ProcessInfo.processInfo.environment["SHOT_TWITCHDOWN"] == "1"
        let status = down ? try? ActivityRadar.TwitchStatus.decode(Data(#"{"components":[{"name":"Chat","status":"degraded_performance"},{"name":"Video Playback","status":"operational"}],"incidents":[{"name":"Chat messages delayed","status":"investigating","shortlink":null}]}"#.utf8)) : nil
        ActivityRadarCenter.shared.poseForScreenshot(upcoming: upcoming, releases: [release], status: status, reminders: ["posed-u1"])
        let first = activity(live[2])
        let second = activity(live[11])
        let whispers = [
            Whisper(id: "w1", partner: first, text: String(localized: "are you coming to the watch party saturday?", comment: "Demo whisper in the Activity screenshot"), at: now.addingTimeInterval(-50 * 60), isOutgoing: false),
            Whisper(id: "w2", partner: first, text: String(localized: "yes, wouldn't miss it", comment: "Demo whisper in the Activity screenshot"), at: now.addingTimeInterval(-48 * 60), isOutgoing: true),
            Whisper(id: "w3", partner: first, text: String(localized: "great, I saved you a seat in the raid", comment: "Demo whisper in the Activity screenshot"), at: now.addingTimeInterval(-3 * 60), isOutgoing: false),
            Whisper(id: "w4", partner: second, text: String(localized: "thanks for the gift sub earlier!", comment: "Demo whisper in the Activity screenshot"), at: now.addingTimeInterval(-5 * 3_600), isOutgoing: false),
        ]
        WhisperCenter.shared.poseForScreenshot(whispers, granted: true, readThrough: [second.id: now])
    }
    #endif
}

extension LiveAlertsViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .status:
            statusTapped()
        case .twitch:
            let link = radar.status?.incidents.first { $0.status != "resolved" }?.shortlink ?? "https://status.twitch.com"
            if let url = URL(string: link) { UIApplication.shared.open(url) }
        case .whisperPrompt:
            askForWhispers()
        case .whisper(let id):
            openWhisper(partnerID: id)
        case .comingUp(let id):
            switch comingUpByID[id] {
            case .stream(let upcoming):
                openChannel(id: upcoming.channel.id, login: upcoming.channel.login, name: upcoming.channel.name, live: false)
            case .release(let release):
                openGame(release.parentName.isEmpty ? release.name : release.parentName)
            case nil:
                break
            }
        case .alert(let id):
            guard let alert = alertsByID[id] else { return }
            open(alert)
        case nil:
            break
        }
    }

    private func open(_ alert: LiveAlert) {
        switch alert.kind {
        case .video:
            Task {
                guard let vod = try? await TwitchAPIClient.shared.video(id: alert.extra.itemID) else { return openChannel(alert) }
                navigationController?.pushViewController(VODViewController(vod: vod), animated: true)
            }
        case .clip:
            Task {
                guard let clip = try? await TwitchAPIClient.shared.clip(id: alert.extra.itemID) else { return openChannel(alert) }
                present(ClipFeedViewController(clips: [clip], startIndex: 0, pager: nil), animated: true)
            }
        case .release:
            openGame(alert.gameName.isEmpty ? alert.name : alert.gameName)
        default:
            openChannel(alert)
        }
    }

    private func openChannel(_ alert: LiveAlert) {
        openChannel(id: alert.channelID, login: alert.login, name: alert.displayName, live: liveStream(for: alert) != nil, game: alert.gameName, title: alert.title)
    }

    private func openChannel(id: String, login: String, name: String, live: Bool, game: String = "", title: String = "") {
        let channel = ChannelInfo(id: id, broadcasterLogin: login, broadcasterName: name, gameID: "", gameName: game, title: title, language: "", tags: [], isLive: live)
        navigationController?.pushViewController(ChannelViewController(channel: channel), animated: true)
    }

    /// Finds the game's Twitch category by name and opens its streams.
    private func openGame(_ name: String) {
        Task {
            let found = (try? await api.searchCategories(query: name, after: nil, first: 5).items) ?? []
            guard let category = found.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) ?? found.first else { return }
            navigationController?.pushViewController(TopViewController(mode: .game(category), api: api), animated: true)
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, case .alert(let id)? = dataSource.itemIdentifier(for: path), let alert = alertsByID[id], alert.kind != .release else { return nil }
        return ChannelActions.configuration(login: alert.login, broadcasterID: alert.channelID, name: alert.displayName, from: self)
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
