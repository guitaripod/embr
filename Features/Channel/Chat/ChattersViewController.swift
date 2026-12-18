import Combine
import UIKit
import EmbrCore
import MidgarCore

/// Who is in a channel's chat: everyone who has spoken since the chat opened, grouped like Twitch's own list
/// (broadcaster, staff, moderators, VIPs), with Embr's Founding Members next, then subscribers, viewers and bots, each
/// with how much they said and when. The count of everyone connected comes from IVR; a moderator also sees the people
/// connected who have not said anything, which Twitch names only to moderators. Tapping someone opens their card.
@MainActor
final class ChattersViewController: UIViewController {
    struct Context {
        let channelID: String
        let channelLogin: String
        let viewerID: String?
        let canListLurkers: Bool
    }

    enum Section: Hashable {
        case role(ChatterRole)
        case foundingMembers
        case quiet
    }

    enum Item: Hashable {
        case chatter(Chatter)
        case quiet(ChannelUser)
    }

    var onSelect: ((ChatUser) -> Void)?
    var onMention: ((ChatUser) -> Void)?

    private let context: Context
    private let presence: ChatPresence
    private let lookups: ChatterLookupClient
    private let settings: SettingsStore
    private var cancellables = Set<AnyCancellable>()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let summaryLabel = UILabel()
    private let scope = UISegmentedControl(items: [String(localized: "Everyone"), String(localized: "Last 10 Minutes")])
    private let emptyLabel = UILabel()
    private let searchController = UISearchController(searchResultsController: nil)
    private var connectedCount: Int?
    private var quietUsers: [ChannelUser] = []
    private var quietTotal: Int?
    private var sectionCounts: [Section: Int] = [:]
    private static let recentWindow: TimeInterval = 600
    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .named
        return formatter
    }()

    init(
        context: Context,
        presence: ChatPresence,
        lookups: ChatterLookupClient = .shared,
        settings: SettingsStore = .shared
    ) {
        self.context = context
        self.presence = presence
        self.lookups = lookups
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The list in a sheet of its own with a navigation bar for its title and search.
    func inSheet() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "In Chat")
        view.backgroundColor = Theme.background
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        setUpSearch()
        setUpList()
        let header = makeHeader()
        view.addSubview(header)
        view.addSubview(collectionView)
        view.addSubview(emptyLabel)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 40),
            emptyLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        presence.changes
            .sink { [weak self] in self?.reload() }
            .store(in: &cancellables)
        reload()
        loadCounts()
    }

    private func setUpSearch() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = String(localized: "Search chatters")
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.autocorrectionType = .no
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
    }

    private func makeHeader() -> UIView {
        summaryLabel.font = .preferredFont(forTextStyle: .subheadline)
        summaryLabel.adjustsFontForContentSizeCategory = true
        summaryLabel.textColor = Theme.secondaryText
        summaryLabel.numberOfLines = 0
        scope.selectedSegmentIndex = 0
        scope.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.reload()
        }, for: .valueChanged)
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [scope, summaryLabel])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func setUpList() {
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.headerMode = .supplementary
        configuration.backgroundColor = .clear
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.swipeActions(at: indexPath)
        }
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .onDrag
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            cell.contentConfiguration = self.content(for: item)
            cell.backgroundConfiguration = UIBackgroundConfiguration.listCell()
            cell.accessories = [.disclosureIndicator()]
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, indexPath in
            guard let self, let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.header()
            content.text = self.title(for: section)
            content.secondaryText = self.sectionCounts[section].map { "\($0)" }
            content.prefersSideBySideTextAndSecondaryText = true
            if section == .foundingMembers {
                content.image = UIImage(systemName: "flame.fill")
                content.imageProperties.tintColor = SupporterAccent.ember.color
            }
            view.contentConfiguration = content
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func content(for item: Item) -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell()
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.textProperties.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .semibold))
        content.imageProperties.reservedLayoutSize = CGSize(width: 28, height: 28)
        content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
        switch item {
        case .chatter(let chatter):
            let look = SupporterDirectory.shared.look(for: chatter.user.id)
            content.text = chatter.user.displayName
            content.textProperties.color = look?.color.color ?? Theme.readableUsernameColor(chatter.user.color)
            content.secondaryText = detail(for: chatter, number: look?.number)
            let role = look != nil && Self.membersSectionRoles.contains(chatter.role) ? nil : chatter.role
            content.image = UIImage(systemName: role.map(Self.symbol) ?? "flame.fill")
            content.imageProperties.tintColor = role.map(Self.tint) ?? look?.color.color
        case .quiet(let user):
            content.text = user.userName
            content.textProperties.color = Theme.primaryText
            content.secondaryText = String(localized: "Connected, hasn't chatted")
            content.image = UIImage(systemName: "eye")
            content.imageProperties.tintColor = Theme.secondaryText
        }
        return content
    }

    private func detail(for chatter: Chatter, number: Int?) -> String {
        var parts: [String] = []
        if let number { parts.append(String(localized: "Founding Member #\(number)")) }
        if chatter.messageCount > 0 {
            parts.append(String(localized: "\(chatter.messageCount) messages"))
        }
        let now = Date()
        parts.append(Self.relative.localizedString(for: min(chatter.lastSeen, now), relativeTo: now))
        if let months = chatter.subscriberMonths, months > 0 {
            parts.append(String(localized: "Subscribed \(months) months"))
        }
        if chatter.isFirstTimeChatter {
            parts.append(String(localized: "First time here"))
        }
        return parts.joined(separator: " · ")
    }

    /// The roles a Founding Member is listed among the members for; the channel's own people stay under their role.
    private static let membersSectionRoles: Set<ChatterRole> = [.subscriber, .viewer]

    private func reload() {
        let query = searchController.searchBar.text ?? ""
        let since = scope.selectedSegmentIndex == 1 ? Date().addingTimeInterval(-Self.recentWindow) : nil
        let sections = presence.roster.sections(matching: query, activeSince: since)
        var members: [Chatter] = []
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        var counts: [Section: Int] = [:]
        var grouped: [(Section, [Chatter])] = []
        for section in sections {
            var chatters = section.chatters
            if Self.membersSectionRoles.contains(section.role) {
                let found = chatters.filter { SupporterDirectory.shared.contains($0.user.id) }
                members += found
                chatters.removeAll { SupporterDirectory.shared.contains($0.user.id) }
            }
            grouped.append((.role(section.role), chatters))
        }
        let membersIndex = grouped.firstIndex { section, _ in
            if case .role(let role) = section { return role >= .subscriber }
            return false
        } ?? grouped.count
        grouped.insert((.foundingMembers, members.sorted { $0.lastSeen > $1.lastSeen }), at: membersIndex)
        for (section, chatters) in grouped where !chatters.isEmpty {
            snapshot.appendSections([section])
            snapshot.appendItems(chatters.map(Item.chatter), toSection: section)
            counts[section] = chatters.count
        }
        let named = Set(sections.flatMap(\.chatters).map(\.user.login))
        let quiet = filteredQuiet(query: query, excluding: named)
        if since == nil, !quiet.isEmpty {
            snapshot.appendSections([.quiet])
            snapshot.appendItems(quiet.map(Item.quiet), toSection: .quiet)
            counts[.quiet] = quiet.count
        }
        let changedCounts = counts != sectionCounts
        sectionCounts = counts
        if changedCounts { snapshot.reloadSections(snapshot.sectionIdentifiers) }
        dataSource.apply(snapshot, animatingDifferences: view.window != nil)
        updateSummary(spoken: sections.reduce(0) { $0 + $1.chatters.count }, recent: since != nil)
        emptyLabel.isHidden = snapshot.numberOfItems > 0
        emptyLabel.text = query.isEmpty
            ? String(localized: "Nobody has chatted yet. People show up here as they talk.")
            : String(localized: "No chatters match “\(query)”")
    }

    private func filteredQuiet(query: String, excluding named: Set<String>) -> [ChannelUser] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let needle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        return quietUsers.filter { user in
            !named.contains(user.userLogin) && (needle.isEmpty || user.userLogin.contains(needle) || user.userName.lowercased().contains(needle))
        }
    }

    private func updateSummary(spoken: Int, recent: Bool) {
        var parts: [String] = []
        if let connected = quietTotal ?? connectedCount, connected > 0 {
            parts.append(String(localized: "\(connected) connected"))
        }
        parts.append(recent
            ? String(localized: "\(spoken) chatted in the last 10 minutes")
            : String(localized: "\(spoken) chatted since you joined"))
        summaryLabel.text = parts.joined(separator: " · ")
    }

    private func loadCounts() {
        Task { [weak self] in
            guard let self else { return }
            if self.context.canListLurkers, let viewerID = self.context.viewerID {
                await self.loadQuiet(moderatorID: viewerID)
            }
            guard self.quietTotal == nil, self.settings.current.chatterLookupsEnabled else { return }
            self.connectedCount = await self.lookups.chatterCount(channel: self.context.channelLogin)
            self.reload()
        }
    }

    private func loadQuiet(moderatorID: String) async {
        do {
            let result = try await TwitchAPIClient.shared.chatters(broadcasterID: context.channelID, moderatorID: moderatorID)
            quietUsers = result.users.sorted { $0.userLogin < $1.userLogin }
            quietTotal = result.total
            MidgarLog.info("chatters: \(result.users.count) of \(result.total) listed", category: .chat)
            reload()
        } catch {
            MidgarLog.notice("chatters: list failed: \(error)", category: .chat)
        }
    }

    private func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let onMention, let user = user(at: indexPath) else { return nil }
        let mention = UIContextualAction(style: .normal, title: String(localized: "Mention")) { [weak self] _, _, done in
            done(true)
            self?.dismiss(animated: true) { onMention(user) }
        }
        mention.image = UIImage(systemName: "at")
        mention.backgroundColor = Theme.accent
        return UISwipeActionsConfiguration(actions: [mention])
    }

    private func user(at indexPath: IndexPath) -> ChatUser? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .chatter(let chatter): chatter.user
        case .quiet(let user): ChatUser(id: user.userID, login: user.userLogin, displayName: user.userName)
        case nil: nil
        }
    }

    private func title(for section: Section) -> String {
        switch section {
        case .foundingMembers: String(localized: "Founding Members")
        case .quiet: String(localized: "Watching Quietly")
        case .role(let role):
            switch role {
            case .broadcaster: String(localized: "Broadcaster")
            case .staff: String(localized: "Twitch Staff")
            case .moderator: String(localized: "Moderators")
            case .vip: String(localized: "VIPs")
            case .subscriber: String(localized: "Subscribers")
            case .viewer: String(localized: "Viewers")
            case .bot: String(localized: "Bots")
            }
        }
    }

    private static func symbol(_ role: ChatterRole) -> String {
        switch role {
        case .broadcaster: "video.fill"
        case .staff: "wrench.and.screwdriver.fill"
        case .moderator: "shield.lefthalf.filled"
        case .vip: "diamond.fill"
        case .subscriber: "star.fill"
        case .viewer: "person.fill"
        case .bot: "gearshape.fill"
        }
    }

    private static func tint(_ role: ChatterRole) -> UIColor {
        switch role {
        case .broadcaster: .systemRed
        case .staff: .systemPurple
        case .moderator: .systemGreen
        case .vip: .systemPink
        case .subscriber: Theme.accent
        case .viewer, .bot: Theme.secondaryText
        }
    }
}

extension ChattersViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let user = user(at: indexPath) else { return }
        onSelect?(user)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let user = user(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            var actions: [UIMenuElement] = []
            if let onMention = self?.onMention {
                actions.append(UIAction(title: String(localized: "Mention"), image: UIImage(systemName: "at")) { _ in
                    self?.dismiss(animated: true) { onMention(user) }
                })
            }
            actions.append(UIAction(title: String(localized: "Copy Name"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = user.login
                Haptics.selection()
            })
            return UIMenu(children: actions)
        })
    }
}

extension ChattersViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        reload()
    }
}
