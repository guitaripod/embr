import Combine
import UIKit
import EmbrCore
import MidgarCore

/// Who is in a channel's chat. Chatting lists everyone who has spoken since the chat opened, grouped like Twitch's own
/// list (broadcaster, staff, moderators, VIPs), with Embr's Founding Members next, then subscribers, viewers and bots,
/// sorted by when they last spoke, how much they said or name. A moderator also gets Everyone: every account
/// connected, which Twitch names only to moderators, a thousand at a time as the list scrolls. Each row carries the
/// person's picture. Tapping someone opens their card. Rows are keyed by person, so a new message redraws its row in
/// place; the order catches up at most every two seconds and never under a finger.
@MainActor
final class ChattersViewController: UIViewController {
    struct Context {
        let channelID: String
        let channelLogin: String
        let viewerID: String?
        let canListLurkers: Bool
        let badges: BadgeCatalog
    }

    enum Section: Hashable {
        case role(ChatterRole)
        case foundingMembers
        case everyone
    }

    enum Item: Hashable {
        case chatter(String)
        case connected(String)
        case loadMore
    }

    private enum Mode: Int {
        case chatting
        case everyone
    }

    private enum Sort: String, CaseIterable {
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
    private let sortButton = UIButton(type: .system)
    private let modeControl = UISegmentedControl(items: [String(localized: "Chatting"), String(localized: "Everyone")])
    private let emptyLabel = UILabel()
    private let searchController = UISearchController(searchResultsController: nil)
    private var mode = Mode.chatting
    private lazy var sort = settings.current.chattersSort.flatMap(Sort.init(rawValue:)) ?? .recent
    private var connectedCount: Int?
    private var everyone: [ChannelUser] = []
    private var everyoneIDs = Set<String>()
    private var everyoneTotal: Int?
    private var everyoneCursor: String?
    private var everyoneExhausted = false
    private var loadingPage = false
    private var sectionCounts: [Section: Int] = [:]
    private var chatters: [String: Chatter] = [:]
    private var connectedUsers: [String: ChannelUser] = [:]
    private var lastReorder = Date.distantPast
    private var reorderTask: Task<Void, Never>?
    private static let reorderInterval: TimeInterval = 2
    private let images: ImageLoading = AppContainer.shared.images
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
        setContentScrollView(collectionView)
        let header = makeHeader()
        view.addSubview(header)
        view.addSubview(collectionView)
        view.addSubview(emptyLabel)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: guide.topAnchor, constant: 2),
            header.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 40),
            emptyLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        presence.changes
            .sink { [weak self] in self?.refresh() }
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
        summaryLabel.numberOfLines = 1
        summaryLabel.adjustsFontSizeToFitWidth = true
        summaryLabel.minimumScaleFactor = 0.8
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
        let stack = UIStackView(arrangedSubviews: [modeControl, summaryRow])
        stack.axis = .vertical
        stack.spacing = 6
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
                self.settings.update { $0.chattersSort = option == .recent ? nil : option.rawValue }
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
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.headerMode = .supplementary
        configuration.headerTopPadding = 0
        configuration.backgroundColor = .clear
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.swipeActions(at: indexPath)
        }
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
            section.boundarySupplementaryItems.forEach { $0.pinToVisibleBounds = true }
            return section
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .onDrag
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        let person = UICollectionView.CellRegistration<ChatterCell, Item> { [weak self] cell, _, item in
            guard let self, let model = self.model(for: item, traits: cell.traitCollection) else { return }
            cell.configure(model, images: self.images)
            cell.backgroundConfiguration = UIBackgroundConfiguration.listCell()
            cell.accessibilityLabel = self.spokenLabel(for: item)
        }
        let loading = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, _ in
            var content = UIListContentConfiguration.cell()
            content.text = String(localized: "Loading more…")
            content.textProperties.color = Theme.secondaryText
            content.textProperties.alignment = .center
            cell.contentConfiguration = content
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, indexPath in
            guard let self, let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            self.configure(header: view, for: section)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            item == .loadMore
                ? collectionView.dequeueConfiguredReusableCell(using: loading, for: indexPath, item: item)
                : collectionView.dequeueConfiguredReusableCell(using: person, for: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func configure(header view: UICollectionViewListCell, for section: Section) {
        var content = UIListContentConfiguration.header()
        content.text = title(for: section)
        content.secondaryText = headerCount(for: section)
        content.prefersSideBySideTextAndSecondaryText = true
        content.directionalLayoutMargins.top = 6
        content.directionalLayoutMargins.bottom = 6
        let symbol: String?
        let tint: UIColor
        switch section {
        case .foundingMembers: (symbol, tint) = ("flame.fill", SupporterAccent.ember.color)
        case .role(let role): (symbol, tint) = (Self.symbol(role), Self.tint(role))
        case .everyone: (symbol, tint) = ("person.2.fill", Theme.secondaryText)
        }
        content.image = symbol.flatMap { UIImage(systemName: $0) }
        content.imageProperties.tintColor = tint
        content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        view.contentConfiguration = content
        view.backgroundConfiguration = UIBackgroundConfiguration.listHeader()
    }

    /// Puts the new counts on the headers on screen, since reloading a section to change its count redraws every row.
    private func refreshVisibleHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard let view = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? UICollectionViewListCell,
                  let section = dataSource.sectionIdentifier(for: indexPath.section) else { continue }
            configure(header: view, for: section)
        }
    }

    private func headerCount(for section: Section) -> String? {
        if section == .everyone, let total = everyoneTotal {
            return total.formatted()
        }
        return sectionCounts[section].map { $0.formatted() }
    }

    private func model(for item: Item, traits: UITraitCollection) -> ChatterCell.Model? {
        switch item {
        case .chatter(let id):
            guard let chatter = chatters[id] else { return nil }
            let look = SupporterDirectory.shared.look(for: chatter.user.id)
            let nameColor = look.map { Theme.readableNameColor($0.color.color) } ?? Theme.readableUsernameColor(chatter.user.color)
            var badges = context.badges.resolve(badges: chatter.badges, userID: chatter.user.id)
            if let look { badges.append(look.badge) }
            let now = Date()
            return ChatterCell.Model(
                name: chatter.user.displayName,
                nameColor: nameColor,
                picture: avatars.picture(for: chatter.user.id) ?? avatars.letter(chatter.user.displayName, color: nameColor, traits: traits),
                badges: badges,
                when: Self.relative.localizedString(for: min(chatter.lastSeen, now), relativeTo: now),
                line: chatter.lastMessage ?? String(localized: "\(chatter.messageCount) messages"),
                lineIsQuote: chatter.lastMessage != nil,
                stats: stats(for: chatter, number: look?.number)
            )
        case .connected(let id):
            guard let user = connectedUsers[id] else { return nil }
            return ChatterCell.Model(
                name: user.userName,
                nameColor: Theme.primaryText,
                picture: avatars.picture(for: user.userID) ?? avatars.letter(user.userName, color: Theme.secondaryText, traits: traits),
                badges: [],
                when: nil,
                line: String(localized: "Watching, hasn't chatted"),
                lineIsQuote: false,
                stats: NSAttributedString()
            )
        case .loadMore:
            return nil
        }
    }

    /// What stands out about someone, as symbols and numbers at the end of their row: a first-timer's sparkles, their
    /// Founding Member number, bits cheered here, subscription months and how many messages they sent.
    private func stats(for chatter: Chatter, number: Int?) -> NSAttributedString {
        let font = UIFont.monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .semibold)
        let line = NSMutableAttributedString()
        func add(_ symbol: String, _ value: String?, _ color: UIColor) {
            if line.length > 0 { line.append(NSAttributedString(string: "  ", attributes: [.font: font])) }
            if let image = UIImage(systemName: symbol)?.withTintColor(color, renderingMode: .alwaysOriginal) {
                let attachment = NSTextAttachment(image: image)
                let height = font.capHeight + 1
                attachment.bounds = CGRect(x: 0, y: -0.5, width: height * image.size.width / max(image.size.height, 1), height: height)
                line.append(NSAttributedString(attachment: attachment))
            }
            if let value { line.append(NSAttributedString(string: "\u{2009}" + value, attributes: [.font: font, .foregroundColor: color])) }
        }
        if chatter.isFirstTimeChatter { add("sparkles", nil, .systemGreen) }
        if let number { add("flame.fill", "\(number)", SupporterAccent.ember.color) }
        if chatter.bits > 0 { add("suit.diamond.fill", chatter.bits.formatted(.number.notation(.compactName)), .systemPurple) }
        if let months = chatter.subscriberMonths, months > 0 { add("star.fill", "\(months)", Theme.accent) }
        if chatter.messageCount > 0 { add("text.bubble.fill", chatter.messageCount.formatted(.number.notation(.compactName)), Theme.secondaryText) }
        return line
    }

    private func spokenLabel(for item: Item) -> String? {
        switch item {
        case .chatter(let id):
            guard let chatter = chatters[id] else { return nil }
            let number = SupporterDirectory.shared.look(for: chatter.user.id)?.number
            return [chatter.user.displayName, detail(for: chatter, number: number), chatter.lastMessage]
                .compactMap { $0 }
                .joined(separator: ", ")
        case .connected(let id):
            return connectedUsers[id].map { "\($0.userName), \(String(localized: "Watching, hasn't chatted"))" }
        case .loadMore:
            return String(localized: "Loading more…")
        }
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

    /// A change in the chat: what people said redraws their rows where they stand at once, and new people and a new
    /// order wait until two seconds after the last reordering and until no finger is on the list.
    private func refresh() {
        guard reorderTask == nil else {
            redrawInPlace()
            return
        }
        let wait = Self.reorderInterval - Date().timeIntervalSince(lastReorder)
        guard wait > 0 || collectionView.isTracking || collectionView.isDecelerating else {
            reload()
            return
        }
        redrawInPlace()
        reorderTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(wait, 0.3)))
            guard let self, !Task.isCancelled else { return }
            self.reorderTask = nil
            self.refresh()
        }
    }

    /// Redraws the rows on screen with what the roster knows now, keeping the list's order and members.
    private func redrawInPlace() {
        let visible = collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }.filter { $0 != .loadMore }
        for case .chatter(let id) in visible {
            if let known = chatters[id], let fresh = presence.roster.chatter(for: known.user) { chatters[id] = fresh }
        }
        updateSummary(spoken: presence.roster.count)
        guard !visible.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(visible)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reload() {
        reorderTask?.cancel()
        reorderTask = nil
        lastReorder = Date()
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
        let current = dataSource.snapshot()
        let kept = Set(current.itemIdentifiers).intersection(snapshot.itemIdentifiers).filter { $0 != .loadMore }
        snapshot.reconfigureItems(Array(kept))
        let sameShape = current.sectionIdentifiers == snapshot.sectionIdentifiers && current.itemIdentifiers == snapshot.itemIdentifiers
        sectionCounts = counts
        dataSource.apply(snapshot, animatingDifferences: !sameShape && view.window != nil && !Motion.reduced)
        refreshVisibleHeaders()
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
            let ordered = sorted(chatters)
            for chatter in ordered { self.chatters[chatter.user.id] = chatter }
            snapshot.appendItems(ordered.map { Item.chatter($0.user.id) }, toSection: section)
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
            .map { user -> Item in
                if let chatter = presence.roster.chatter(for: ChatUser(id: user.userID, login: user.userLogin, displayName: user.userName)) {
                    chatters[user.userID] = chatter
                    return .chatter(user.userID)
                }
                connectedUsers[user.userID] = user
                return .connected(user.userID)
            }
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
        var snapshot = dataSource.snapshot()
        let present = ids.flatMap { [Item.chatter($0), Item.connected($0)] }.filter { snapshot.indexOfItem($0) != nil }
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
        case .chatter(let id): chatters[id]?.user
        case .connected(let id): connectedUsers[id].map { ChatUser(id: $0.userID, login: $0.userLogin, displayName: $0.userName) }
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
        case .chatter(let id), .connected(let id): avatars.want(id, scale: traitCollection.displayScale)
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
