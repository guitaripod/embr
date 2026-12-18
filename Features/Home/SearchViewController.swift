import UIKit
import Combine
import EmbrCore
import MidgarCore

@MainActor
final class SearchViewController: UIViewController {
    private enum Section: Int, Hashable, CaseIterable {
        case recent
        case channels
        case categories

        var title: String {
            switch self {
            case .recent: return String(localized: "Recent Searches")
            case .channels: return String(localized: "Channels")
            case .categories: return String(localized: "Categories")
            }
        }
    }

    private enum Item: Hashable {
        case recent(String)
        case channel(ChannelInfo)
        case category(GameCategory)
    }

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

    private var searchTask: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var discoverCategories: [GameCategory] = []
    private var discoverTask: Task<Void, Never>?
    private let widthWatch = LayoutWidthWatch()
    private var keyboardFocus: ListKeyboardFocus?
    private let recents = RecentSearches()

    /// Whether the screen is showing the categories it browses when nothing is typed, rather than
    /// results. A search screen on a wide canvas otherwise leaves most of the window empty.
    private var showsDiscover: Bool {
        (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        #if DEBUG
        if let query = ScreenshotHarness.searchQuery {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                self.searchController.isActive = true
                self.searchController.searchBar.text = query
                self.performSearch(query)
            }
        } else {
            loadDiscover()
        }
        #else
        loadDiscover()
        #endif
    }

    /// Fills an empty search screen with the categories the app already browses, so a wide canvas
    /// starts with a way in rather than a lone prompt.
    private func loadDiscover() {
        guard discoverCategories.isEmpty, discoverTask == nil else { return }
        let api = self.api
        discoverTask = Task { [weak self] in
            let page = try? await api.topCategories(after: nil, first: 18)
            guard let self else { return }
            self.discoverTask = nil
            guard !Task.isCancelled, let items = page?.items, !items.isEmpty else { return }
            self.discoverCategories = items
            if self.showsDiscover { self.applyDiscover() }
        }
    }

    private func applyDiscover() {
        let recent = recents.all
        guard !discoverCategories.isEmpty || !recent.isEmpty else { return }
        keyboardFocus?.clear()
        emptyView.isHidden = true
        loadingIndicator.stopAnimating()
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !recent.isEmpty {
            snapshot.appendSections([.recent])
            snapshot.appendItems(recent.map(Item.recent), toSection: .recent)
        }
        if !discoverCategories.isEmpty {
            snapshot.appendSections([.categories])
            snapshot.appendItems(discoverCategories.map(Item.category), toSection: .categories)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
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
        searchController.searchBar.scopeButtonTitles = [String(localized: "All"), String(localized: "Live")]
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
                let section = self?.dataSource?.sectionIdentifier(for: index) ?? .channels
                let grid = StreamListLayout.usesCards(environment.traitCollection)
                if section == .recent {
                    return self?.recentSection(grid: grid)
                }
                if section == .categories {
                    let layoutSection = StreamListLayout.categoriesSection(environment: environment, fold: StreamListLayout.foldGrid(in: self?.collectionView))
                    if let header = self?.headerItem() {
                        StreamListLayout.attachHeader(header, to: layoutSection)
                    }
                    return layoutSection
                }
                guard grid else {
                    var config = UICollectionLayoutListConfiguration(appearance: .plain)
                    config.backgroundColor = .clear
                    config.headerMode = .supplementary
                    return NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
                }
                let layoutSection = StreamListLayout.channelRowsSection(
                    environment: environment, estimatedHeight: 60, fold: StreamListLayout.foldGrid(in: self?.collectionView))
                layoutSection.contentInsets.bottom = 16
                if let header = self?.headerItem() {
                    StreamListLayout.attachHeader(header, to: layoutSection)
                }
                return layoutSection
            }
        }
    }

    /// Recent searches as capsules on a rail that scrolls sideways, lined up with the headers.
    private func recentSection(grid: Bool) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .estimated(120), heightDimension: .estimated(34))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 8
        section.orthogonalScrollingBehavior = .continuous
        section.contentInsetsReference = grid ? .layoutMargins : .none
        section.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: grid ? 0 : 16, bottom: 14, trailing: grid ? 0 : 16)
        section.supplementaryContentInsetsReference = .none
        section.boundarySupplementaryItems = [headerItem()]
        return section
    }

    private var usesGrid: Bool { StreamListLayout.usesCards(traitCollection) }

    private func title(for section: Section) -> String {
        if section == .categories, showsDiscover {
            return String(localized: "Browse categories")
        }
        return section.title
    }

    private func headerItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(36)),
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
    }

    private func setUpDataSource() {
        let channelRegistration = UICollectionView.CellRegistration<SearchChannelCell, ChannelInfo> { [weak self] cell, _, channel in
            cell.configure(with: channel, alignsWithMargins: self?.usesGrid == true)
        }
        let recentRegistration = UICollectionView.CellRegistration<RecentSearchChipCell, String> { cell, _, query in
            cell.configure(with: query)
        }
        let categoryRegistration = UICollectionView.CellRegistration<CategoryCell, GameCategory> { cell, _, category in
            cell.configure(with: category)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, indexPath in
            guard let self else { return }
            let section = self.dataSource.snapshot().sectionIdentifiers[indexPath.section]
            var content = header.defaultContentConfiguration()
            if self.usesGrid {
                content.directionalLayoutMargins.leading = 0
            }
            content.text = self.title(for: section)
            content.textProperties.color = Theme.secondaryText
            content.textProperties.font = .systemFont(ofSize: 13, weight: .semibold)
            if section == .recent, !self.usesGrid {
                content.directionalLayoutMargins.leading = 16
            }
            header.contentConfiguration = content
            header.accessories = section == .recent ? [.customView(configuration: self.clearRecentsAccessory())] : []
        }

        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .recent(let query):
                return collectionView.dequeueConfiguredReusableCell(using: recentRegistration, for: indexPath, item: query)
            case .channel(let channel):
                return collectionView.dequeueConfiguredReusableCell(using: channelRegistration, for: indexPath, item: channel)
            case .category(let category):
                return collectionView.dequeueConfiguredReusableCell(using: categoryRegistration, for: indexPath, item: category)
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
    }

    private func clearRecentsAccessory() -> UICellAccessory.CustomViewConfiguration {
        var config = UIButton.Configuration.plain()
        config.title = String(localized: "Clear")
        config.buttonSize = .small
        config.baseForegroundColor = Theme.accent
        let button = UIButton(configuration: config)
        button.addAction(UIAction { [weak self] _ in self?.clearRecents() }, for: .primaryActionTriggered)
        return .init(customView: button, placement: .trailing(), reservedLayoutWidth: .actual)
    }

    private func clearRecents() {
        recents.clear()
        applyDiscover()
    }

    private func setUpEmptyState() {
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyView)
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)
        NSLayoutConstraint.activate([
            emptyView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func performSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchTask?.cancel()
            searchTask = nil
            loadingIndicator.stopAnimating()
            if discoverCategories.isEmpty && recents.all.isEmpty {
                applyResults(channels: [], categories: [])
                emptyView.setMessage(String(localized: "Search for channels and categories."))
                emptyView.isHidden = false
                loadDiscover()
            } else {
                applyDiscover()
                if discoverCategories.isEmpty { loadDiscover() }
            }
            return
        }
        searchTask?.cancel()
        let api = self.api
        let liveOnly = searchController.searchBar.selectedScopeButtonIndex == 1
        emptyView.isHidden = true
        loadingIndicator.startAnimating()
        searchTask = Task { [weak self] in
            async let channelsResult = try? api.searchChannels(query: trimmed, liveOnly: liveOnly, after: nil, first: 12)
            async let categoriesResult = liveOnly ? nil : (try? api.searchCategories(query: trimmed, after: nil, first: 12))
            let channelsPage = await channelsResult
            let categoriesPage = await categoriesResult
            if Task.isCancelled { return }
            guard let self else { return }
            self.loadingIndicator.stopAnimating()
            let channels = Self.liveFirst(channelsPage?.items ?? [])
            let categories = categoriesPage?.items ?? []
            self.applyResults(channels: channels, categories: categories)
            if channelsPage == nil && categoriesPage == nil {
                self.emptyView.setMessage(String(localized: "Couldn't search — check your connection."))
            } else {
                self.emptyView.setMessage(String(localized: "No results for \"\(trimmed)\"."))
            }
            self.emptyView.isHidden = !(channels.isEmpty && categories.isEmpty)
        }
    }

    /// Live channels ahead of offline ones, each group in Twitch's order of relevance.
    private static func liveFirst(_ channels: [ChannelInfo]) -> [ChannelInfo] {
        channels.filter(\.isLive) + channels.filter { !$0.isLive }
    }

    private func applyResults(channels: [ChannelInfo], categories: [GameCategory]) {
        keyboardFocus?.clear()
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !channels.isEmpty {
            snapshot.appendSections([.channels])
            snapshot.appendItems(channels.map(Item.channel), toSection: .channels)
        }
        if !categories.isEmpty {
            snapshot.appendSections([.categories])
            snapshot.appendItems(categories.map(Item.category), toSection: .categories)
        }
        dataSource.apply(snapshot, animatingDifferences: true)
    }
}

extension SearchViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            self?.performSearch(text)
        }
    }
}

extension SearchViewController: UISearchBarDelegate {
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        recents.record(searchBar.text ?? "")
        searchBar.resignFirstResponder()
    }
}

extension SearchViewController: UICollectionViewDragDelegate {
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: any UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        guard case let .channel(channel)? = dataSource.itemIdentifier(for: indexPath) else { return [] }
        return ChannelActions.dragItems(id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName)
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
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        if case .recent(let query) = item {
            searchAgain(query)
            return
        }
        recents.record(searchController.searchBar.text ?? "")
        switch item {
        case .recent:
            break
        case .channel(let channel):
            navigationController?.pushViewController(ChannelViewController(channel: channel), animated: true)
        case .category(let category):
            navigationController?.pushViewController(TopViewController(mode: .game(category), api: api), animated: true)
        }
    }

    /// Runs a recent search again, as if it had been typed.
    private func searchAgain(_ query: String) {
        searchController.isActive = true
        searchController.searchBar.text = query
        performSearch(query)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        if case .recent(let query)? = dataSource.itemIdentifier(for: indexPath) {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                UIMenu(children: [UIAction(title: String(localized: "Remove"), image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in
                    self?.recents.remove(query)
                    self?.applyDiscover()
                }])
            })
        }
        guard case let .channel(channel)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return ChannelActions.configuration(login: channel.broadcasterLogin, broadcasterID: channel.id, name: channel.broadcasterName, from: self)
    }
}
