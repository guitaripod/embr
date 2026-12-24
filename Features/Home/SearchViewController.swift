import UIKit
import Combine
import EmbrCore
import MidgarCore

@MainActor
final class SearchViewController: UIViewController {
    private let api: TwitchAPIProviding
    private let searchController = UISearchController(searchResultsController: nil)
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let emptyView = EmptyStateView(symbol: "magnifyingglass", message: String(localized: "Search for channels and categories."))
    private let loadingIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.hidesWhenStopped = true
        indicator.color = Theme.secondaryText
        return indicator
    }()

    private lazy var homeLoader = SearchHomeLoader(api: api)
    private lazy var resultsLoader = SearchResultsLoader(api: api)
    private var home: SearchHomeLoader.Result?
    private var homeTask: Task<Void, Never>?
    private var results: SearchResults?
    private var searchTask: Task<Void, Never>?
    private var moreTask: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var issued: (query: String, scope: SearchScope)?
    private var sort: SearchSort = .relevance
    private var language: String?
    private var circleAvatars: [String: URL] = [:]
    private var circleAvatarTask: Task<Void, Never>?
    private var avatarTask: Task<Void, Never>?
    private var requestedAvatars = Set<String>()
    private let widthWatch = LayoutWidthWatch()
    private var keyboardFocus: ListKeyboardFocus?
    private let recents = RecentSearches()
    private var pasted = PastedLink()

    private var typedQuery: String {
        (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the screen is showing what it suggests before anything is typed, rather than results.
    private var showsHome: Bool { typedQuery.isEmpty }

    private var scope: SearchScope {
        SearchScope(rawValue: searchController.searchBar.selectedScopeButtonIndex) ?? .all
    }

    init(api: TwitchAPIProviding = TwitchAPIClient.shared) {
        self.api = api
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Search")
        tabBarItem = UITabBarItem(title: String(localized: "Search"), image: UIImage(systemName: "magnifyingglass"), selectedImage: UIImage(systemName: "magnifyingglass"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setUpSearch()
        setUpCollectionView()
        keyboardFocus = ListKeyboardFocus(collectionView: collectionView)
        setUpDataSource()
        setUpEmptyState()
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: SearchViewController, _) in
            controller.applySearchPlacement()
            controller.collectionView.collectionViewLayout.invalidateLayout()
            var snapshot = controller.dataSource.snapshot()
            guard !snapshot.sectionIdentifiers.isEmpty else { return }
            snapshot.reloadSections(snapshot.sectionIdentifiers)
            controller.dataSource.apply(snapshot, animatingDifferences: false)
        }
        applyHome()
        #if DEBUG
        if let offset = ScreenshotRouter.option("SearchScroll").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self else { return }
                self.searchController.searchBar.resignFirstResponder()
                self.collectionView.setContentOffset(CGPoint(x: 0, y: offset - self.collectionView.adjustedContentInset.top), animated: false)
            }
        }
        if let query = ScreenshotHarness.searchQuery {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                self.searchController.isActive = true
                if let scope = ScreenshotRouter.option("SearchScope").flatMap(Int.init) {
                    self.searchController.searchBar.selectedScopeButtonIndex = scope
                }
                if let sort = ScreenshotRouter.option("SearchSort").flatMap(SearchSort.init(rawValue:)) { self.sort = sort }
                self.searchController.searchBar.text = query
                self.performSearch(query)
            }
            if let next = ScreenshotRouter.option("SearchThen") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    self?.searchController.searchBar.text = next
                    self?.performSearch(next)
                }
            }
            return
        }
        #endif
        loadHome()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if showsHome, !homeLoader.isFresh, homeTask == nil, home != nil { loadHome() }
    }

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + ListKeyboardFocus.keyCommands(action: #selector(keyboardFocusCommand(_:)))
    }

    @objc private func keyboardFocusCommand(_ command: UIKeyCommand) {
        keyboardFocus?.handle(command)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("search", feature: true)
        becomeFirstResponderWhenIdle()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isFirstResponder { resignFirstResponder() }
    }

    /// The search field owns the keys while it is being edited, so the list waits until the viewer has left it.
    private func becomeFirstResponderWhenIdle() {
        guard !searchController.isActive, !isFirstResponder else { return }
        guard navigationController?.topViewController === self, presentedViewController == nil else { return }
        becomeFirstResponder()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        widthWatch.invalidateIfNeeded(collectionView)
    }

    /// Turning a phone moves the field between the bar and the line under it, and the keyboard goes as it leaves its old
    /// place. Whoever was typing goes on typing.
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        guard searchController.searchBar.searchTextField.isEditing else { return }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self, self.searchController.isActive else { return }
            self.searchController.searchBar.becomeFirstResponder()
        }
    }

    /// ⌘F lands here with the field ready to type into.
    func focusSearchField() {
        navigationController?.popToViewController(self, animated: false)
        searchController.isActive = true
        DispatchQueue.main.async { [weak self] in
            self?.searchController.searchBar.becomeFirstResponder()
        }
    }

    func scrollToTop() {
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
    }

    private func setUpSearch() {
        searchController.searchBar.delegate = self
        searchController.searchResultsUpdater = self
        searchController.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = String(localized: "Channels & categories")
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.autocorrectionType = .no
        searchController.searchBar.scopeButtonTitles = SearchScope.allCases.map(\.title)
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        applySearchPlacement()
        definesPresentationContext = true
    }

    /// A sideways window has 291 points of height and cannot spend 52 of them on a search bar that
    /// sits under the title, so the field moves into the navigation bar there.
    private func applySearchPlacement() {
        guard OrientationCoordinator.isSideways(traitCollection) else {
            navigationItem.preferredSearchBarPlacement = .stacked
            return
        }
        if #available(iOS 26.0, *) {
            navigationItem.preferredSearchBarPlacement = .integrated
        } else {
            navigationItem.preferredSearchBarPlacement = .inline
        }
    }

    private func setUpCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.runsUnderSideBars()
        collectionView.preservesSuperviewLayoutMargins = true
        Fold.invalidateLayout(of: collectionView)
        collectionView.delegate = self
        collectionView.dragDelegate = self
        collectionView.keyboardDismissMode = .onDrag
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            MainActor.assumeIsolated {
                guard let self else { return nil }
                let section = self.dataSource?.sectionIdentifier(for: index) ?? .channels
                return SearchLayout.section(section, scope: self.scope, environment: environment, fold: StreamListLayout.foldGrid(in: self.collectionView))
            }
        }
    }

    private var usesGrid: Bool { StreamListLayout.usesCards(traitCollection) }

    private func setUpDataSource() {
        let channelRegistration = UICollectionView.CellRegistration<SearchChannelCell, RankedChannel> { [weak self] cell, _, result in
            guard let self else { return }
            cell.configure(
                with: result, query: self.results?.query ?? self.typedQuery, alignsWithMargins: self.usesGrid,
                avatarURL: self.circleAvatars[result.id])
        }
        let recentRegistration = UICollectionView.CellRegistration<RecentSearchChipCell, String> { cell, _, query in
            cell.configure(with: query)
        }
        let categoryRegistration = UICollectionView.CellRegistration<CategoryCell, CategoryTile> { cell, _, tile in
            cell.configure(with: tile.category, detail: tile.detail, viewers: tile.viewers, badge: tile.badge, badgeAccessibility: tile.badgeAccessibility)
        }
        let rowRegistration = UICollectionView.CellRegistration<StreamCell, LiveStream> { [weak self] cell, _, stream in
            cell.configure(with: stream, avatarURL: self?.avatarURL(for: stream.userID))
        }
        let cardRegistration = UICollectionView.CellRegistration<StreamCardCell, LiveStream> { [weak self] cell, _, stream in
            cell.configure(with: stream, avatarURL: self?.avatarURL(for: stream.userID))
        }
        let refineRegistration = UICollectionView.CellRegistration<SearchRefineBarCell, SearchRefineState> { [weak self] cell, _, state in
            self?.configureRefineBar(cell, state: state)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, indexPath in
            guard let self else { return }
            let section = self.dataSource.snapshot().sectionIdentifiers[indexPath.section]
            self.configureHeader(header, for: section)
        }

        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .recent(let query):
                return collectionView.dequeueConfiguredReusableCell(using: recentRegistration, for: indexPath, item: query)
            case .channel(let channel, _):
                return collectionView.dequeueConfiguredReusableCell(using: channelRegistration, for: indexPath, item: channel)
            case .category(let tile):
                return collectionView.dequeueConfiguredReusableCell(using: categoryRegistration, for: indexPath, item: tile)
            case .refine(let state):
                return collectionView.dequeueConfiguredReusableCell(using: refineRegistration, for: indexPath, item: state)
            case .stream(let stream, let section):
                let rail = section != .liveIn
                if rail || StreamListLayout.usesCards(self?.traitCollection ?? collectionView.traitCollection) {
                    return collectionView.dequeueConfiguredReusableCell(using: cardRegistration, for: indexPath, item: stream)
                }
                return collectionView.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: stream)
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
    }

    private func configureHeader(_ header: UICollectionViewListCell, for section: Section) {
        var content = header.defaultContentConfiguration()
        if usesGrid {
            content.directionalLayoutMargins.leading = 0
        } else if section == .recent || SearchLayout.isRail(section, scope: scope) {
            content.directionalLayoutMargins.leading = 16
        }
        content.text = SearchLayout.title(for: section, popular: home?.popular.isEmpty == false, spotlight: results?.spotlight?.name)
        content.textProperties.color = section.isHome && section != .recent ? Theme.primaryText : Theme.secondaryText
        content.textProperties.font = section.isHome && section != .recent
            ? UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
            : SectionHeaderView.font
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.secondaryText = SearchLayout.subtitle(for: section, popular: home?.popular.isEmpty == false)
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        content.textToSecondaryTextVerticalPadding = 2
        header.contentConfiguration = content
        switch section {
        case .recent:
            header.accessories = [.customView(configuration: headerButton(String(localized: "Clear")) { [weak self] in self?.clearRecents() })]
        case .liveIn:
            header.accessories = [.customView(configuration: headerButton(String(localized: "See All")) { [weak self] in self?.openSpotlight() })]
        case .channels where scope == .all && (results?.channels.count ?? 0) > Self.allScopeChannels:
            header.accessories = [.customView(configuration: headerButton(String(localized: "See All")) { [weak self] in self?.switchScope(to: .channels) })]
        case .categories where scope == .all && (results?.categories.count ?? 0) > 4:
            header.accessories = [.customView(configuration: headerButton(String(localized: "See All")) { [weak self] in self?.switchScope(to: .categories) })]
        default:
            header.accessories = []
        }
    }

    private func headerButton(_ title: String, action: @escaping () -> Void) -> UICellAccessory.CustomViewConfiguration {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.buttonSize = .small
        config.baseForegroundColor = Theme.accent
        let button = UIButton(configuration: config)
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        return .init(customView: button, placement: .trailing(), reservedLayoutWidth: .actual)
    }

    private func avatarURL(for userID: String) -> URL? {
        home?.avatars[userID] ?? circleAvatars[userID] ?? FavoritesLiveMonitor.shared.avatars[userID]
    }

    private func clearRecents() {
        recents.clear()
        applyHome()
    }

    /// How many channels All shows before See All leads to the rest.
    static let allScopeChannels = 5

    private func switchScope(to scope: SearchScope) {
        searchController.searchBar.selectedScopeButtonIndex = scope.rawValue
        searchBar(searchController.searchBar, selectedScopeButtonIndexDidChange: scope.rawValue)
    }

    private func openSpotlight() {
        guard let category = results?.spotlight else { return }
        recents.record(results?.query ?? "")
        navigationController?.pushViewController(TopViewController(mode: .game(category), api: api), animated: true)
    }

    private func setUpEmptyState() {
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        emptyView.isHidden = true
        view.addSubview(emptyView)
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)
        let room = view.messageRoom()
        NSLayoutConstraint.activate([
            emptyView.centerXAnchor.constraint(equalTo: room.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: room.centerYAnchor),
            emptyView.leadingAnchor.constraint(greaterThanOrEqualTo: room.leadingAnchor, constant: 32),
            emptyView.trailingAnchor.constraint(lessThanOrEqualTo: room.trailingAnchor, constant: -32),
            loadingIndicator.centerXAnchor.constraint(equalTo: room.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: room.centerYAnchor)
        ])
    }

    private func loadHome() {
        homeTask?.cancel()
        if home == nil, recents.all.isEmpty { loadingIndicator.startAnimating() }
        homeTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await self.homeLoader.load()
            self.homeTask = nil
            guard !Task.isCancelled else { return }
            if let loaded { self.home = loaded }
            if self.showsHome { self.applyHome() }
        }
    }

    /// The screen before anything is typed: recent searches, the viewer's channels live now, streams picked for them,
    /// their categories, the ones climbing Twitch, and every category to browse.
    private func applyHome() {
        keyboardFocus?.clear()
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let recent = recents.all
        if !recent.isEmpty {
            snapshot.appendSections([.recent])
            snapshot.appendItems(recent.map(Item.recent), toSection: .recent)
        }
        if let home {
            let plan = home.home
            append(plan.jumpBackIn.map { .stream($0, .jumpBackIn) }, to: .jumpBackIn, in: &snapshot)
            let picks = plan.forYou.isEmpty ? home.popular : plan.forYou
            append(picks.map { .stream($0, .forYou) }, to: .forYou, in: &snapshot)
            append(plan.yourCategories.filter { !$0.category.boxArtURLTemplate.isEmpty }.map { ranked in
                .category(CategoryTile(category: ranked.category, section: .yourCategories, viewers: ranked.viewers, detail: nil, badge: nil, badgeAccessibility: nil))
            }, to: .yourCategories, in: &snapshot)
            append(plan.rising.map { .category(Self.risingTile($0)) }, to: .rising, in: &snapshot)
            append(home.browse.map { .category(CategoryTile(category: $0, section: .browse, detail: nil, badge: nil, badgeAccessibility: nil)) }, to: .browse, in: &snapshot)
        }
        let hasContent = !snapshot.sectionIdentifiers.isEmpty
        if hasContent { loadingIndicator.stopAnimating() }
        emptyView.setMessage(String(localized: "Search for channels and categories."))
        emptyView.isHidden = hasContent || homeTask != nil
        dataSource.apply(snapshot, animatingDifferences: false)
        reconfigureVisibleHeaders()
    }

    private func append(_ items: [Item], to section: Section, in snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        guard !items.isEmpty else { return }
        snapshot.appendSections([section])
        snapshot.appendItems(items, toSection: section)
    }

    private static func risingTile(_ rising: RisingCategory) -> CategoryTile {
        let badge = rising.climb.map { "▲ \($0)" } ?? String(localized: "NEW")
        let spoken = rising.climb.map { String(localized: "up \($0) places") } ?? String(localized: "new in the top 100")
        return CategoryTile(
            category: rising.category, section: .rising,
            detail: String(localized: "#\(rising.rank) on Twitch"), badge: badge, badgeAccessibility: spoken)
    }

    private func performSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if isAlreadyIssued(trimmed) { return }
        searchTask?.cancel()
        moreTask?.cancel()
        moreTask = nil
        guard !trimmed.isEmpty else {
            searchTask = nil
            issued = nil
            results = nil
            language = nil
            loadingIndicator.stopAnimating()
            applyHome()
            if !homeLoader.isFresh, homeTask == nil { loadHome() }
            return
        }
        loadCircleAvatars()
        let scope = self.scope
        issued = (trimmed, scope)
        if results == nil {
            emptyView.isHidden = true
            applyResults()
            if dataSource.snapshot().numberOfItems == 0 { loadingIndicator.startAnimating() }
        }
        searchTask = Task { [weak self] in
            guard let self else { return }
            let found = await self.resultsLoader.search(trimmed, scope: scope)
            guard !Task.isCancelled else { return }
            self.searchTask = nil
            self.loadingIndicator.stopAnimating()
            if self.results?.query != found.query { self.language = nil }
            self.results = found
            self.applyResults(animated: true)
        }
    }

    /// Whether this exact search is already running or answered, so a field that reports the same text twice does not
    /// ask Twitch twice. A failed answer can always be asked again.
    private func isAlreadyIssued(_ query: String) -> Bool {
        guard !query.isEmpty, let issued, issued.query == query, issued.scope == scope else { return false }
        if searchTask != nil { return true }
        guard let results, results.query == query, results.scope == scope else { return false }
        return !results.failed
    }

    /// The viewer's own channels that answer what is typed, shown the moment a letter is, before Twitch answers.
    private func ownMatches(_ query: String) -> [RankedChannel] {
        guard !query.isEmpty, scope != .categories else { return [] }
        var live: [String: LiveStream] = [:]
        for stream in FollowedLiveService.shared.liveStreams + FavoritesLiveMonitor.shared.liveStreams + (home?.home.jumpBackIn ?? []) {
            live[stream.userID] = stream
        }
        var seen = Set<String>()
        var pool: [ChannelInfo] = []
        let favorites = FavoritesStore.shared.channels.map { ($0.id, $0.login, $0.name) }
        let watched = WatchHistoryStore.shared.recent.map { ($0.id, $0.login, $0.name) }
        let followed = FollowedLiveService.shared.liveStreams.map { ($0.userID, $0.userLogin, $0.userName) }
        for (id, login, name) in favorites + watched + followed where seen.insert(id).inserted {
            let stream = live[id]
            pool.append(ChannelInfo(
                id: id, broadcasterLogin: login, broadcasterName: name, gameID: stream?.gameID ?? "",
                gameName: stream?.gameName ?? "", title: stream?.title ?? "", language: stream?.language ?? "",
                isLive: stream != nil))
        }
        let matching = pool.filter {
            max(SearchText.match(query, in: $0.broadcasterLogin), SearchText.match(query, in: $0.broadcasterName)) >= .allWords
        }
        let ranked = SearchRanking.channels(matching, query: query, streams: live, sort: .relevance)
        return Array(ranked.filter { scope != .live || $0.isLive }.prefix(4))
    }

    /// Fetches the pictures of the viewer's own channels once a search starts, for the rows that show them.
    private func loadCircleAvatars() {
        guard circleAvatarTask == nil else { return }
        let ids = Array(Set(FavoritesStore.shared.channels.map(\.id) + WatchHistoryStore.shared.recent.map(\.id))
            .subtracting(FavoritesLiveMonitor.shared.avatars.keys)).sorted()
        guard !ids.isEmpty else { return }
        let api = self.api
        circleAvatarTask = Task { [weak self] in
            let users = (try? await api.users(ids: Array(ids.prefix(100)))) ?? []
            guard let self else { return }
            for user in users {
                if let url = user.profileImageURL { self.circleAvatars[user.id] = url }
            }
            var snapshot = self.dataSource.snapshot()
            guard snapshot.sectionIdentifiers.contains(.yours) else { return }
            snapshot.reconfigureItems(snapshot.itemIdentifiers(inSection: .yours))
            await self.dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    /// Lays out the results as the viewer has sorted and filtered them, the viewer's own channels first.
    private func applyResults(animated: Bool = false) {
        guard !showsHome else { return }
        #if DEBUG
        let started = CFAbsoluteTimeGetCurrent()
        defer {
            collectionView.layoutIfNeeded()
            MidgarLog.info("search results laid out in \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms (\(dataSource.snapshot().numberOfItems) items)", category: .ui)
        }
        #endif
        keyboardFocus?.clear()
        let query = typedQuery
        let scope = self.scope
        let own = ownMatches(query)
        let ownIDs = Set(own.map(\.id))
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        append(own.map { .channel($0, .yours) }, to: .yours, in: &snapshot)
        var shown = own.count
        if let results, results.scope == scope {
            let known = Set(FavoritesStore.shared.channels.map(\.id)).union(WatchHistoryStore.shared.recent.map(\.id))
            var seen = ownIDs
            var channels = results.channelPages.flatMap { page in
                SearchRanking.channels(page, query: results.query, streams: results.streams, known: known, sort: sort, language: language)
            }.filter { seen.insert($0.id).inserted }
            if scope == .all { channels = Array(channels.prefix(Self.allScopeChannels)) }
            let listed = ownIDs.union(channels.map(\.id))
            let liveIn = Array(SearchRanking.streams(results.spotlightStreams, sort: sort, language: language)
                .filter { !listed.contains($0.userID) }
                .prefix(scope == .live ? 12 : 6))
            var categories: [RankedCategory] = []
            if scope != .live {
                var seenCategories = Set<String>()
                let categorySort: SearchSort = sort == .newest ? .relevance : sort
                categories = results.categoryPages.flatMap { page in
                    SearchRanking.categories(page, query: results.query, live: results.categoryTotals, taste: tasteWeights, sort: categorySort)
                }.filter { seenCategories.insert($0.id).inserted }
            }
            let channelItems = channels.map { Item.channel($0, .channels) }
            let categoryItems = categories.map { ranked in
                Item.category(CategoryTile(category: ranked.category, section: .categories, viewers: ranked.viewers, detail: nil, badge: nil, badgeAccessibility: nil))
            }
            if scope == .all, Self.categoriesLead(categories, channels: own + channels, query: results.query) {
                append(categoryItems, to: .categories, in: &snapshot)
                append(liveIn.map { .stream($0, .liveIn) }, to: .liveIn, in: &snapshot)
                append(channelItems, to: .channels, in: &snapshot)
            } else {
                append(channelItems, to: .channels, in: &snapshot)
                append(categoryItems, to: .categories, in: &snapshot)
                append(liveIn.map { .stream($0, .liveIn) }, to: .liveIn, in: &snapshot)
            }
            shown += channels.count + liveIn.count + categories.count
            if shown > 1 || sort != .relevance || language != nil {
                let languages = SearchRanking.languages(channels: results.channels, streams: results.spotlightStreams)
                let state = SearchRefineState(sort: sort, language: language, languages: languages.map(\.code), counts: languages.map(\.count))
                if let first = snapshot.sectionIdentifiers.first {
                    snapshot.insertSections([.refine], beforeSection: first)
                } else {
                    snapshot.appendSections([.refine])
                }
                snapshot.appendItems([.refine(state)], toSection: .refine)
            }
            if shown == 0 {
                if results.failed {
                    emptyView.setMessage(String(localized: "Couldn't search — check your connection."))
                } else if language != nil {
                    emptyView.setMessage(String(localized: "No results in \(Self.languageNamed(language ?? "")) for \"\(results.query)\"."))
                } else {
                    emptyView.setMessage(String(localized: "No results for \"\(results.query)\"."))
                }
            }
            emptyView.isHidden = shown > 0
        } else {
            emptyView.isHidden = true
        }
        dataSource.apply(snapshot, animatingDifferences: animated && !UIAccessibility.isReduceMotionEnabled)
        reconfigureVisibleHeaders()
        loadMissingAvatars()
    }

    /// Headers keep their section's identity from one search to the next, so the diff never asks for them again: the
    /// ones on screen are filled in afresh, or "Live in" would still name the last search's game.
    private func reconfigureVisibleHeaders() {
        let kind = UICollectionView.elementKindSectionHeader
        let sections = dataSource.snapshot().sectionIdentifiers
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) where indexPath.section < sections.count {
            guard let header = collectionView.supplementaryView(forElementKind: kind, at: indexPath) as? UICollectionViewListCell else { continue }
            configureHeader(header, for: sections[indexPath.section])
        }
    }

    /// Fetches the pictures of live channels shown without one, in one request, and draws them in.
    private func loadMissingAvatars() {
        guard avatarTask == nil else { return }
        let snapshot = dataSource.snapshot()
        let missing = snapshot.itemIdentifiers.compactMap { item -> String? in
            guard case .stream(let stream, _) = item, avatarURL(for: stream.userID) == nil, !requestedAvatars.contains(stream.userID) else { return nil }
            return stream.userID
        }
        guard !missing.isEmpty else { return }
        requestedAvatars.formUnion(missing)
        let api = self.api
        avatarTask = Task { [weak self] in
            let users = (try? await api.users(ids: Array(missing.prefix(100)))) ?? []
            guard let self else { return }
            self.avatarTask = nil
            for user in users {
                if let url = user.profileImageURL { self.circleAvatars[user.id] = url }
            }
            var current = self.dataSource.snapshot()
            let found = Set(users.map(\.id))
            let stale = current.itemIdentifiers.filter { item in
                if case .stream(let stream, _) = item { return found.contains(stream.userID) }
                return false
            }
            guard !stale.isEmpty else { return }
            current.reconfigureItems(stale)
            await self.dataSource.apply(current, animatingDifferences: false)
        }
    }

    /// Whether a search is for a game more than a person: the best category's name answers it better than any
    /// channel's name does, or as well while people are watching the game and no channel of that name is live (a
    /// search for "god of war" wants the game, not the offline account called god_of_war), so its box art and live
    /// streams come before the channels.
    private static func categoriesLead(_ categories: [RankedCategory], channels: [RankedChannel], query: String) -> Bool {
        guard let best = categories.first, best.match >= .allWords else { return false }
        let named = channels.map { channel in
            (match: max(SearchText.match(query, in: channel.channel.broadcasterLogin), SearchText.match(query, in: channel.channel.broadcasterName)),
             live: channel.isLive)
        }
        let bestChannel = named.map(\.match).max() ?? .none
        if best.match != bestChannel { return best.match > bestChannel }
        let liveNamesake = named.contains { $0.match == bestChannel && $0.live }
        return best.viewers > 0 && !liveNamesake
    }

    private var tasteWeights: [String: Double] {
        Dictionary(SearchTasteStore.shared.taste.ranked().map { ($0.category.id, $0.weight) }, uniquingKeysWith: max)
    }

    private func loadMoreIfNeeded(at indexPath: IndexPath) {
        guard moreTask == nil, let results, results.scope.pages, results.scope == scope else { return }
        let hasMore = results.scope == .channels ? results.channelCursor != nil : results.categoryCursor != nil
        guard hasMore else { return }
        let snapshot = dataSource.snapshot()
        guard let section = dataSource.sectionIdentifier(for: indexPath.section),
              section == .channels || section == .categories,
              indexPath.item >= snapshot.numberOfItems(inSection: section) - 8 else { return }
        moreTask = Task { [weak self] in
            guard let self else { return }
            let next = await self.resultsLoader.more(results)
            self.moreTask = nil
            guard !Task.isCancelled, self.results?.query == results.query, self.results?.scope == results.scope else { return }
            self.results = next
            self.applyResults(animated: false)
        }
    }

    /// Fills the chips above the results: the order, and the language when the results come in more than one.
    private func configureRefineBar(_ cell: SearchRefineBarCell, state: SearchRefineState) {
        let scope = self.scope
        var sorts: [SearchSort] = [.relevance, .viewers, .newest, .name]
        if scope == .categories { sorts.removeAll { $0 == .newest } }
        let sortMenu = UIMenu(title: String(localized: "Sort By"), options: .singleSelection, children: sorts.map { option in
            UIAction(title: Self.title(of: option), image: UIImage(systemName: Self.symbol(of: option)), state: option == state.sort ? .on : .off) { [weak self] _ in
                self?.sort = option
                self?.applyResults(animated: true)
            }
        })
        var languageMenu: UIMenu?
        if state.languages.count > 1 || state.language != nil {
            let any = UIAction(title: String(localized: "Any Language"), state: state.language == nil ? .on : .off) { [weak self] _ in
                self?.language = nil
                self?.applyResults(animated: true)
            }
            let each = zip(state.languages, state.counts).prefix(12).map { code, count in
                UIAction(title: Self.languageName(code), subtitle: String(localized: "\(count) results"), state: code == state.language ? .on : .off) { [weak self] _ in
                    self?.language = code
                    self?.applyResults(animated: true)
                }
            }
            languageMenu = UIMenu(title: String(localized: "Language"), options: .singleSelection, children: [any] + each)
        }
        cell.configure(
            sortTitle: Self.title(of: state.sort), sortSymbol: Self.symbol(of: state.sort), sortIsSet: state.sort != .relevance,
            sortMenu: sortMenu,
            languageTitle: state.language.map(Self.languageName) ?? String(localized: "Any Language"),
            languageIsSet: state.language != nil, languageMenu: languageMenu)
    }

    private static func title(of sort: SearchSort) -> String {
        switch sort {
        case .relevance: return String(localized: "Best Match")
        case .viewers: return String(localized: "Most Viewers")
        case .newest: return String(localized: "Recently Started")
        case .name: return String(localized: "Name")
        }
    }

    private static func symbol(of sort: SearchSort) -> String {
        switch sort {
        case .relevance: return "sparkle.magnifyingglass"
        case .viewers: return "person.2"
        case .newest: return "clock"
        case .name: return "textformat"
        }
    }

    private static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)?.localizedCapitalized ?? code.uppercased()
    }

    /// The same name inside a sentence, where most languages write it small.
    private static func languageNamed(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased()
    }
}

extension SearchViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        if let link = pasted.arrived(in: text) {
            openLink(link)
            return
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            debounce?.cancel()
            performSearch("")
            return
        }
        if let issued, issued.query == text.trimmingCharacters(in: .whitespacesAndNewlines), issued.scope == scope { return }
        applyResults()
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            self?.performSearch(text)
        }
    }
}

extension SearchViewController: UISearchBarDelegate {
    /// A Twitch or Embr link in the field leads to what it names instead of being searched for.
    private func openLink(_ link: PastedLink.Found) {
        debounce?.cancel()
        searchController.searchBar.text = ""
        searchController.searchBar.resignFirstResponder()
        DeepLinkRouter.open(link.page, saying: link.lines, from: self)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        if let link = PastedLink.Found(searchBar.text ?? "") {
            openLink(link)
            return
        }
        recents.record(searchBar.text ?? "")
        searchBar.resignFirstResponder()
    }

    func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
        Haptics.selection()
        if scope == .categories, sort == .newest { sort = .relevance }
        guard !showsHome else { return }
        results = nil
        applyResults()
        performSearch(typedQuery)
    }
}

extension SearchViewController: UICollectionViewDragDelegate {
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: any UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .channel(let result, _)?:
            return ChannelActions.dragItems(id: result.channel.id, login: result.channel.broadcasterLogin, name: result.channel.broadcasterName)
        case .stream(let stream, _)?:
            return ChannelActions.dragItems(id: stream.userID, login: stream.userLogin, name: stream.userName)
        default:
            return []
        }
    }
}

extension SearchViewController: EscapeDismissing {
    var canDismissWithEscape: Bool { searchController.isActive }

    func dismissWithEscape() {
        searchController.searchBar.text = nil
        searchController.isActive = false
        searchController.searchBar.resignFirstResponder()
        performSearch("")
        becomeFirstResponderWhenIdle()
    }
}

extension SearchViewController: UISearchControllerDelegate {
    func didDismissSearchController(_ searchController: UISearchController) {
        keyboardFocus?.clear()
        becomeFirstResponderWhenIdle()
    }
}

#if DEBUG
extension SearchViewController {
    func openFirstChannelForScreenshot() {
        guard let first = dataSource.snapshot().itemIdentifiers.first(where: { if case .channel = $0 { true } else { false } }),
              let indexPath = dataSource.indexPath(for: first) else { return }
        collectionView(collectionView, didSelectItemAt: indexPath)
    }
}
#endif

extension SearchViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        loadMoreIfNeeded(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        if case .refine? = dataSource.itemIdentifier(for: indexPath) { return false }
        return true
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        if case .refine = item { return }
        if case .recent(let query) = item {
            searchAgain(query)
            return
        }
        Haptics.selection()
        if !showsHome { recents.record(typedQuery) }
        switch item {
        case .recent, .refine:
            break
        case .channel(let result, _):
            navigationController?.pushViewController(ChannelViewController(channel: Self.opening(result)), animated: true)
        case .stream(let stream, _):
            StreamOpening.open(StreamRouting.channel(from: stream), from: self, zooms: false) {
                StreamOpening.picture(at: indexPath, in: collectionView)
            }
        case .category(let tile):
            navigationController?.pushViewController(TopViewController(mode: .game(tile.category), api: api), animated: true)
        }
    }

    /// The channel as its page should open it: with the live stream's category and title when search knew them.
    private static func opening(_ result: RankedChannel) -> ChannelInfo {
        guard let stream = result.stream else { return result.channel }
        let channel = result.channel
        return ChannelInfo(
            id: channel.id, broadcasterLogin: channel.broadcasterLogin, broadcasterName: channel.broadcasterName,
            gameID: stream.gameID, gameName: stream.gameName, title: stream.title, language: stream.language,
            tags: stream.tags, isLive: true, thumbnailURL: channel.thumbnailURL)
    }

    /// Runs a recent search again, as if it had been typed.
    private func searchAgain(_ query: String) {
        searchController.isActive = true
        searchController.searchBar.text = query
        performSearch(query)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .recent(let query)?:
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                UIMenu(children: [UIAction(title: String(localized: "Remove"), image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in
                    self?.recents.remove(query)
                    self?.applyHome()
                }])
            })
        case .channel(let result, _)?:
            return ChannelActions.configuration(login: result.channel.broadcasterLogin, broadcasterID: result.channel.id, name: result.channel.broadcasterName, from: self)
        case .stream(let stream, _)?:
            return ChannelActions.configuration(login: stream.userLogin, broadcasterID: stream.userID, name: stream.userName, from: self)
        case .category(let tile)? where tile.section == .yourCategories:
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                UIMenu(children: [UIAction(
                    title: String(localized: "Suggest Less of This"), image: UIImage(systemName: "hand.thumbsdown"), attributes: .destructive
                ) { _ in
                    self?.forget(tile.category)
                }])
            })
        default:
            return nil
        }
    }

    /// Drops a category from what Search has learned and works the home out again without it.
    private func forget(_ category: GameCategory) {
        SearchTasteStore.shared.forget(gameID: category.id)
        homeLoader.invalidate()
        loadHome()
    }
}
