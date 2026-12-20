import UIKit
import Combine
import UserNotifications
import EmbrCore
import MidgarCore

/// The viewer's live alerts inbox: who is still on from what they missed at the top with each stream's picture, then
/// two weeks of who went live and which favorites changed category, day by day. A tap opens the channel; a swipe
/// clears an alert or mutes the channel; the menu picks who to hear about.
@MainActor
final class LiveAlertsViewController: UIViewController {
    private enum Section: Hashable {
        case status
        case live
        case day(Date)
    }

    private enum Item: Hashable {
        case status
        case alert(String)
    }

    private let center: LiveAlertCenter
    private let api: TwitchAPIProviding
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

    init(center: LiveAlertCenter = .shared, api: TwitchAPIProviding = TwitchAPIClient.shared) {
        self.center = center
        self.api = api
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Live Alerts", comment: "Live alerts inbox title")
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
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.readNotificationStatus() }
            .store(in: &cancellables)
        render()
        readNotificationStatus()
        if !center.isLoaded { Task { await center.load() } }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("live-alerts")
        FollowedLiveService.shared.refreshNow()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        center.markAllRead()
        shownUnread = []
    }

    private func setUpCollection() {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var list = UICollectionLayoutListConfiguration(appearance: .plain)
            list.backgroundColor = .clear
            list.showsSeparators = false
            let isStatus = self?.dataSource?.sectionIdentifier(for: index) == .status
            list.headerMode = isStatus ? .none : .supplementary
            list.trailingSwipeActionsConfigurationProvider = { [weak self] path in self?.trailingSwipe(at: path) }
            return NSCollectionLayoutSection.list(using: list, layoutEnvironment: environment)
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
        let statusCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = self.statusContent()
            var background = UIBackgroundConfiguration.listCell()
            background.backgroundColor = Theme.surface
            background.cornerRadius = 14
            background.backgroundInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            cell.backgroundConfiguration = background
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collection) { collection, path, item in
            switch item {
            case .status: collection.dequeueConfiguredReusableCell(using: statusCell, for: path, item: item)
            case .alert(let id): collection.dequeueConfiguredReusableCell(using: alertCell, for: path, item: id)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, path in
            guard let self, let section = self.dataSource.sectionIdentifier(for: path.section) else { return }
            var content = UIListContentConfiguration.header()
            content.text = self.headerTitle(section)
            content.textProperties.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 17, weight: .bold))
            content.textProperties.color = Theme.primaryText
            content.textProperties.transform = .none
            if case .live = section {
                content.image = UIImage(systemName: "circle.fill")
                content.imageProperties.tintColor = Theme.liveDot
                content.imageProperties.maximumSize = CGSize(width: 9, height: 9)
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

        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if showsStatus {
            snapshot.appendSections([.status])
            snapshot.appendItems([.status], toSection: .status)
        }
        for (section, items) in sections {
            snapshot.appendSections([section])
            snapshot.appendItems(items.map { .alert($0.id) }, toSection: section)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !UIAccessibility.isReduceMotionEnabled)
        emptyLabel.isHidden = !alerts.isEmpty || !center.isLoaded
        emptyLabel.text = String(localized: "When a channel you follow goes live, it shows up here, and on your lock screen if you like.", comment: "Live alerts inbox, empty")
        lookUpAvatars(alerts)
    }

    private func liveStream(for alert: LiveAlert) -> LiveStream? {
        #if DEBUG
        if let posed = center.posedLive.first(where: { $0.id == alert.streamID }) { return posed }
        #endif
        return FollowedLiveService.shared.liveStreams.first { $0.id == alert.streamID }
    }

    private func headerTitle(_ section: Section) -> String {
        switch section {
        case .status: return ""
        case .live: return String(localized: "Still Live", comment: "Live alerts inbox, the streams from alerts that are still on")
        case .day(let day):
            let calendar = Calendar.current
            if calendar.isDateInToday(day) { return String(localized: "Today", comment: "Live alerts inbox section") }
            if calendar.isDateInYesterday(day) { return String(localized: "Yesterday", comment: "Live alerts inbox section") }
            return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        }
    }

    private var showsStatus: Bool {
        center.mode == .off || notificationStatus == .denied || notificationStatus == .notDetermined
    }

    private func statusContent() -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell()
        content.image = UIImage(systemName: center.mode == .off ? "bell.slash.fill" : "bell.badge.fill")
        content.imageProperties.tintColor = Theme.accent
        content.textProperties.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.numberOfLines = 0
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20)
        if center.mode == .off {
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
            center.mode = .everyone
            return
        }
        switch notificationStatus {
        case .notDetermined:
            Task {
                let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
                MidgarLog.info("live alerts authorization from the inbox granted=\(granted)", category: .app)
                self.readNotificationStatus()
            }
        default:
            guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
            UIApplication.shared.open(url)
        }
    }

    private func lookUpAvatars(_ alerts: [LiveAlert]) {
        let wanted = Set(alerts.map(\.channelID)).subtracting(askedAvatars)
        guard !wanted.isEmpty else { return }
        askedAvatars.formUnion(wanted)
        Task {
            for chunk in Array(wanted).chunked(into: 100) {
                guard let users = try? await api.users(ids: chunk) else { continue }
                for user in users { if let url = user.profileImageURL { avatars[user.id] = url } }
            }
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { item in
                guard case .alert(let id) = item, let alert = alertsByID[id] else { return false }
                return wanted.contains(alert.channelID)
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
            (.everyone, String(localized: "Everyone I Follow", comment: "Live alerts mode"), "bell"),
            (.favorites, String(localized: "Favorites Only", comment: "Live alerts mode"), "star"),
            (.off, String(localized: "Off", comment: "Live alerts mode"), "bell.slash"),
        ]
        let pick = UIMenu(title: String(localized: "Notify Me About", comment: "Live alerts menu"), options: .displayInline, children: modes.map { mode, title, symbol in
            UIAction(title: title, image: UIImage(systemName: symbol), state: center.mode == mode ? .on : .off) { [weak self] _ in
                self?.center.mode = mode
            }
        })
        var items: [UIMenuElement] = [pick]
        if !center.alerts.isEmpty {
            items.append(UIAction(title: String(localized: "Clear All", comment: "Live alerts menu"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                self.center.delete(self.center.alerts.map(\.id))
            })
        }
        return items
    }

    private func trailingSwipe(at path: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .alert(let id)? = dataSource.itemIdentifier(for: path), let alert = alertsByID[id] else { return nil }
        let delete = UIContextualAction(style: .destructive, title: String(localized: "Clear", comment: "Live alerts swipe")) { [weak self] _, _, done in
            self?.center.delete([id])
            done(true)
        }
        delete.image = UIImage(systemName: "trash")
        let muted = center.isMuted(alert.channelID)
        let mute = UIContextualAction(style: .normal, title: muted
            ? String(localized: "Unmute", comment: "Live alerts swipe")
            : String(localized: "Mute", comment: "Live alerts swipe")
        ) { [weak self] _, _, done in
            self?.center.setMuted(alert.channelID, !muted)
            Haptics.selection()
            done(true)
        }
        mute.image = UIImage(systemName: muted ? "bell" : "bell.slash")
        mute.backgroundColor = .systemIndigo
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
        LiveAlertCenter.shared.poseForScreenshot(alerts, unread: 3, live: Array(live.prefix(4)))
    }
    #endif
}

extension LiveAlertsViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .status:
            statusTapped()
        case .alert(let id):
            guard let alert = alertsByID[id] else { return }
            let channel = ChannelInfo(
                id: alert.channelID,
                broadcasterLogin: alert.login,
                broadcasterName: alert.displayName,
                gameID: "",
                gameName: alert.gameName,
                title: alert.title,
                language: "",
                tags: [],
                isLive: liveStream(for: alert) != nil
            )
            navigationController?.pushViewController(ChannelViewController(channel: channel), animated: true)
        case nil:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, case .alert(let id)? = dataSource.itemIdentifier(for: path), let alert = alertsByID[id] else { return nil }
        return ChannelActions.configuration(login: alert.login, broadcasterID: alert.channelID, name: alert.displayName, from: self)
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
