import Combine
import UIKit
import EmbrCore
import MidgarCore

/// Who is in a channel's chat. Chatting lists everyone who has spoken since the chat opened, grouped like Twitch's own
/// list (broadcaster, staff, moderators, VIPs), with Embr's Founding Members next, then subscribers, viewers and bots,
/// sorted by when they last spoke, how much they said or name. A moderator also gets Everyone: every account
/// connected, which Twitch names only to moderators, a thousand at a time as the list scrolls. Each row carries the
/// person's picture. Tapping someone opens their card.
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
        case everyone
    }

    enum Item: Hashable {
        case chatter(Chatter)
        case connected(ChannelUser)
        case loadMore
    }

    private enum Mode: Int {
        case chatting
        case everyone
    }

    private enum Sort: CaseIterable {
        case recent
        case messages
        case name

        var title: String {
            switch self {
            case .recent: String(localized: "Recent")
            case .messages: String(localized: "Most Messages")
            case .name: String(localized: "Name")
            }
        }

        var symbol: String {
            switch self {
            case .recent: "clock"
            case .messages: "text.bubble"
            case .name: "textformat"
            }
        }
    }

    var onSelect: ((ChatUser) -> Void)?
    var onMention: ((ChatUser) -> Void)?

    private let context: Context
    private let presence: ChatPresence
    private let lookups: ChatterLookupClient
    private let settings: SettingsStore
    private let avatars: ChatterAvatars
    private var cancellables = Set<AnyCancellable>()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let summaryLabel = UILabel()
    private let noteLabel = UILabel()
    private let sortButton = UIButton(type: .system)
    private let modeControl = UISegmentedControl(items: [String(localized: "Chatting"), String(localized: "Everyone")])
    private let emptyLabel = UILabel()
    private let searchController = UISearchController(searchResultsController: nil)
    private var mode = Mode.chatting
    private var sort = Sort.recent
    private var connectedCount: Int?
    private var everyone: [ChannelUser] = []
    private var everyoneIDs = Set<String>()
    private var everyoneTotal: Int?
    private var everyoneCursor: String?
    private var everyoneExhausted = false
    private var loadingPage = false
    private var sectionCounts: [Section: Int] = [:]
    private var itemsByUserID: [String: Item] = [:]
    private static let pageSize = 1000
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
        settings: SettingsStore = .shared,
        avatars: ChatterAvatars = .shared
    ) {
        self.context = context
        self.presence = presence
        self.lookups = lookups
        self.settings = settings
        self.avatars = avatars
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
            collectionView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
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
        avatars.loaded
            .sink { [weak self] ids in self?.redrawPictures(of: ids) }
            .store(in: &cancellables)
        reload()
        loadCount()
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
        modeControl.selectedSegmentIndex = Mode.chatting.rawValue
        modeControl.isHidden = !context.canListLurkers
        modeControl.addAction(UIAction { [weak self] _ in self?.switchMode() }, for: .valueChanged)

        summaryLabel.font = .preferredFont(forTextStyle: .subheadline)
        summaryLabel.adjustsFontForContentSizeCategory = true
        summaryLabel.textColor = Theme.secondaryText
        summaryLabel.numberOfLines = 0
        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var sortConfig = UIButton.Configuration.plain()
        sortConfig.imagePlacement = .trailing
        sortConfig.imagePadding = 4
        sortConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 0)
        sortConfig.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        sortButton.configuration = sortConfig
        sortButton.showsMenuAsPrimaryAction = true
        sortButton.setContentHuggingPriority(.required, for: .horizontal)
        sortButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        updateSortButton()

        noteLabel.font = .preferredFont(forTextStyle: .caption1)
        noteLabel.adjustsFontForContentSizeCategory = true
        noteLabel.textColor = .tertiaryLabel
        noteLabel.numberOfLines = 0
        noteLabel.text = String(localized: "Twitch shows everyone connected only to the channel's moderators, so this lists the people who have chatted.")
        noteLabel.isHidden = context.canListLurkers

        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let summaryRow = UIStackView(arrangedSubviews: [summaryLabel, sortButton])
        summaryRow.spacing = 8
        summaryRow.alignment = .center
        let stack = UIStackView(arrangedSubviews: [modeControl, summaryRow, noteLabel])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(10, after: modeControl)
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func updateSortButton() {
        sortButton.configuration?.attributedTitle = AttributedString(sort.title, attributes: AttributeContainer([
            .font: UIFont.preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        ]))
        sortButton.menu = UIMenu(title: String(localized: "Sort By"), children: Sort.allCases.map { option in
            UIAction(title: option.title, image: UIImage(systemName: option.symbol), state: option == sort ? .on : .off) { [weak self] _ in
                guard let self, self.sort != option else { return }
                Haptics.selection()
                self.sort = option
                self.updateSortButton()
                self.reload()
            }
        })
        sortButton.accessibilityLabel = String(localized: "Sort By")
        sortButton.accessibilityValue = sort.title
        sortButton.isHidden = mode == .everyone
    }

    private func switchMode() {
        Haptics.selection()
        mode = Mode(rawValue: modeControl.selectedSegmentIndex) ?? .chatting
        updateSortButton()
        if mode == .everyone, everyone.isEmpty { loadNextPage() }
        reload()
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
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
            cell.contentConfiguration = self.content(for: item, traits: cell.traitCollection)
            cell.backgroundConfiguration = UIBackgroundConfiguration.listCell()
            cell.accessories = self.accessories(for: item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, indexPath in
            guard let self, let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.header()
            content.text = self.title(for: section)
            content.secondaryText = self.headerCount(for: section)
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

    private func headerCount(for section: Section) -> String? {
        if section == .everyone, let total = everyoneTotal {
            return total.formatted()
        }
        return sectionCounts[section].map { $0.formatted() }
    }

    private func content(for item: Item, traits: UITraitCollection) -> UIContentConfiguration {
        if item == .loadMore {
            var content = UIListContentConfiguration.cell()
            content.text = String(localized: "Loading more…")
            content.textProperties.color = Theme.secondaryText
            content.textProperties.alignment = .center
            return content
        }
        var content = UIListContentConfiguration.subtitleCell()
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.textProperties.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .semibold))
        content.textToSecondaryTextVerticalPadding = 2
        let side = ChatterAvatars.side
        content.imageProperties.reservedLayoutSize = CGSize(width: side, height: side)
        content.imageProperties.maximumSize = CGSize(width: side, height: side)
        content.imageProperties.cornerRadius = side / 2
        content.imageToTextPadding = 12
        switch item {
        case .chatter(let chatter):
            let look = SupporterDirectory.shared.look(for: chatter.user.id)
            let nameColor = look.map { Theme.readableNameColor($0.color.color) } ?? Theme.readableUsernameColor(chatter.user.color)
            content.text = chatter.user.displayName
            content.textProperties.color = nameColor
            content.secondaryText = detail(for: chatter, number: look?.number)
            content.image = avatars.picture(for: chatter.user.id) ?? avatars.letter(chatter.user.displayName, color: nameColor, traits: traits)
        case .connected(let user):
            content.text = user.userName
            content.textProperties.color = Theme.primaryText
            content.secondaryText = String(localized: "Watching, hasn't chatted")
            content.image = avatars.picture(for: user.userID) ?? avatars.letter(user.userName, color: Theme.secondaryText, traits: traits)
        case .loadMore:
            break
        }
        return content
    }

    /// The channel's own people wear their role at the row's end, since Everyone and Founding Members mix them.
    private func accessories(for item: Item) -> [UICellAccessory] {
        guard case .chatter(let chatter) = item else {
            return item == .loadMore ? [] : [.disclosureIndicator()]
        }
        guard [.broadcaster, .staff, .moderator, .vip].contains(chatter.role) else { return [.disclosureIndicator()] }
        let icon = UIImageView(image: UIImage(systemName: Self.symbol(chatter.role), withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote)))
        icon.tintColor = Self.tint(chatter.role)
        icon.accessibilityLabel = title(for: .role(chatter.role))
        return [.customView(configuration: .init(customView: icon, placement: .trailing(), reservedLayoutWidth: .actual)), .disclosureIndicator()]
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
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        var counts: [Section: Int] = [:]
        let spoken: Int
        switch mode {
        case .chatting:
            spoken = appendChatting(to: &snapshot, counts: &counts, query: query)
        case .everyone:
            spoken = presence.roster.count
            appendEveryone(to: &snapshot, counts: &counts, query: query)
        }
        itemsByUserID = Dictionary(snapshot.itemIdentifiers.compactMap { item in
            switch item {
            case .chatter(let chatter): (chatter.user.id, item)
            case .connected(let user): (user.userID, item)
            case .loadMore: nil
            }
        }, uniquingKeysWith: { first, _ in first })
        let changedCounts = counts != sectionCounts
        sectionCounts = counts
        if changedCounts { snapshot.reloadSections(snapshot.sectionIdentifiers) }
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !Motion.reduced)
        updateSummary(spoken: spoken)
        emptyLabel.isHidden = snapshot.numberOfItems > 0 || (mode == .everyone && loadingPage)
        emptyLabel.text = query.isEmpty
            ? String(localized: "Nobody has chatted yet. People show up here as they talk.")
            : String(localized: "No chatters match “\(query)”")
    }

    private func appendChatting(to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>, counts: inout [Section: Int], query: String) -> Int {
        let sections = presence.roster.sections(matching: query)
        var members: [Chatter] = []
        var grouped: [(Section, [Chatter])] = []
        for section in sections {
            var chatters = section.chatters
            if Self.membersSectionRoles.contains(section.role) {
                members += chatters.filter { SupporterDirectory.shared.contains($0.user.id) }
                chatters.removeAll { SupporterDirectory.shared.contains($0.user.id) }
            }
            grouped.append((.role(section.role), chatters))
        }
        let membersIndex = grouped.firstIndex { section, _ in
            if case .role(let role) = section { return role >= .subscriber }
            return false
        } ?? grouped.count
        grouped.insert((.foundingMembers, members), at: membersIndex)
        for (section, chatters) in grouped where !chatters.isEmpty {
            snapshot.appendSections([section])
            snapshot.appendItems(sorted(chatters).map(Item.chatter), toSection: section)
            counts[section] = chatters.count
        }
        return sections.reduce(0) { $0 + $1.chatters.count }
    }

    private func sorted(_ chatters: [Chatter]) -> [Chatter] {
        switch sort {
        case .recent:
            chatters.sorted { $0.lastSeen > $1.lastSeen }
        case .messages:
            chatters.sorted { $0.messageCount != $1.messageCount ? $0.messageCount > $1.messageCount : $0.lastSeen > $1.lastSeen }
        case .name:
            chatters.sorted { $0.user.displayName.localizedStandardCompare($1.user.displayName) == .orderedAscending }
        }
    }

    /// Everyone connected, in the order Twitch pages them, each shown with what they said here if they spoke.
    private func appendEveryone(to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>, counts: inout [Section: Int], query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let needle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        let items = everyone
            .filter { needle.isEmpty || $0.userLogin.contains(needle) || $0.userName.lowercased().contains(needle) }
            .map { user in presence.roster.chatter(for: ChatUser(id: user.userID, login: user.userLogin, displayName: user.userName)).map(Item.chatter) ?? .connected(user) }
        guard !items.isEmpty || loadingPage else { return }
        snapshot.appendSections([.everyone])
        snapshot.appendItems(items, toSection: .everyone)
        if !everyoneExhausted, needle.isEmpty {
            snapshot.appendItems([.loadMore], toSection: .everyone)
        }
        counts[.everyone] = items.count
    }

    private func updateSummary(spoken: Int) {
        var parts: [String] = []
        if let connected = everyoneTotal ?? connectedCount, connected > 0 {
            parts.append(String(localized: "\(connected) in chat"))
        }
        switch mode {
        case .chatting:
            parts.append(String(localized: "\(spoken) chatted since you joined"))
        case .everyone:
            if let total = everyoneTotal, total > everyone.count {
                parts.append(String(localized: "\(everyone.count) loaded"))
            }
        }
        summaryLabel.text = parts.joined(separator: " · ")
    }

    private func loadCount() {
        guard settings.current.chatterLookupsEnabled, !context.canListLurkers else {
            if context.canListLurkers { loadNextPage() }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            self.connectedCount = await self.lookups.chatterCount(channel: self.context.channelLogin)
            self.reload()
        }
    }

    /// The next thousand connected accounts, asked for when the list nears its end; Twitch may repeat someone across
    /// pages while people come and go, so each appears once.
    private func loadNextPage() {
        guard context.canListLurkers, let moderatorID = context.viewerID, !loadingPage, !everyoneExhausted else { return }
        loadingPage = true
        let cursor = everyoneCursor
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.loadingPage = false
                self.reload()
            }
            do {
                let result = try await TwitchAPIClient.shared.chatters(
                    broadcasterID: self.context.channelID, moderatorID: moderatorID, after: cursor, first: Self.pageSize
                )
                for user in result.page.items where self.everyoneIDs.insert(user.userID).inserted {
                    self.everyone.append(user)
                }
                self.everyoneTotal = result.total
                self.everyoneCursor = result.page.cursor
                self.everyoneExhausted = result.page.cursor == nil
                MidgarLog.info("chatters: \(self.everyone.count) of \(result.total) listed", category: .chat)
            } catch {
                self.everyoneExhausted = true
                MidgarLog.notice("chatters: list failed: \(error)", category: .chat)
            }
        }
    }

    private func redrawPictures(of ids: Set<String>) {
        let items = ids.compactMap { itemsByUserID[$0] }
        var snapshot = dataSource.snapshot()
        let present = items.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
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
        case .connected(let user): ChatUser(id: user.userID, login: user.userLogin, displayName: user.userName)
        case .loadMore, nil: nil
        }
    }

    private func title(for section: Section) -> String {
        switch section {
        case .foundingMembers: String(localized: "Founding Members")
        case .everyone: String(localized: "Everyone Connected")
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
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .chatter(let chatter): avatars.want(chatter.user.id, scale: traitCollection.displayScale)
        case .connected(let user): avatars.want(user.userID, scale: traitCollection.displayScale)
        case .loadMore: loadNextPage()
        case nil: break
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) != .loadMore
    }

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

    #if DEBUG
    /// Switches to Everyone for a screenshot and, with `scrollToEnd`, scrolls to the bottom a few times so the next
    /// pages load.
    func showEveryoneForScreenshot(scrollToEnd: Bool) {
        guard context.canListLurkers else { return }
        modeControl.selectedSegmentIndex = Mode.everyone.rawValue
        switchMode()
        guard scrollToEnd else { return }
        for step in 1...3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 1.5) { [weak self] in
                guard let self else { return }
                let bottom = self.collectionView.contentSize.height - self.collectionView.bounds.height
                    + self.collectionView.adjustedContentInset.bottom
                self.collectionView.setContentOffset(CGPoint(x: 0, y: max(bottom, 0)), animated: false)
            }
        }
    }
    #endif
}
