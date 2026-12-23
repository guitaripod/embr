import UIKit
import Combine
import EmbrCore
import MidgarCore

@MainActor
final class TopViewController: UIViewController {
    enum Mode: Equatable {
        case top
        case game(GameCategory)
    }

    private enum Section: Hashable { case game, recent, main }
    private enum Item: Hashable {
        case gameBanner
        case stream(String)
        case category(GameCategory)
        case recentChannel(WatchedChannel)
    }

    private let mode: Mode
    private let api: TwitchAPIProviding
    private let history: WatchHistoryStore
    private let settings: SettingsStore
    private let favorites: FavoritesLiveMonitor

    private var owesRecents = false
    private let rest = ListRest()
    private var recentChannels: [WatchedChannel] = []
    private var book = StreamBook()
    private var avatars: [String: URL] = [:]
    private var showsRecentRail: Bool {
        mode == .top && settings.current.showsRecentlyWatchedEnabled && !favoritesOnly
    }

    private var favoritesOnly: Bool {
        mode == .top && settings.current.favoritesOnlyTopEnabled
    }

    private let segmented = UISegmentedControl(items: [String(localized: "Streams"), String(localized: "Categories")])
    private var segmentWordsWidth: CGFloat = 0
    private var showsSegmentSymbols = false
    private lazy var titleBar = FoldTitleBar(content: segmented)
    private lazy var favoritesItem = UIBarButtonItem(
        image: UIImage(systemName: "star"),
        style: .plain,
        target: self,
        action: #selector(toggleFavoritesOnly)
    )
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var keyboardFocus: ListKeyboardFocus?
    private let refreshControl = UIRefreshControl()
    private let emptyView = EmptyStateView(symbol: "tv.slash", message: String(localized: "Nothing live here right now."))
    private let loadingIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.hidesWhenStopped = true
        indicator.color = Theme.secondaryText
        return indicator
    }()

    private static var emptyStreamsMessage: String { String(localized: "Nothing live here right now.") }
    private static var emptyCategoriesMessage: String { String(localized: "No categories to show.") }

    private var streamsViewModel: StreamListViewModel!
    private let widthWatch = LayoutWidthWatch()
    private var cancellables = Set<AnyCancellable>()

    private lazy var foregroundRefresh = ForegroundRefresh(
        isOnScreen: { [weak self] in self?.viewIfLoaded?.window != nil },
        action: { [weak self] in self?.reloadInPlace() }
    )

    private static let categoryPageSize = 30
    private static let largestCategoryPage = 100
    private var categories: [GameCategory] = []
    private var categoryCursor: String?
    private var categoryHasMore = true
    private var categoryLoading = false
    private var categoryTask: Task<Void, Never>?

    private var showingCategories = false
    private var gamePage: GamePageData?
    private var gameTask: Task<Void, Never>?

    /// The category this list shows, or nil for Top.
    var gameID: String? {
        if case .game(let category) = mode { category.id } else { nil }
    }

    init(
        mode: Mode = .top,
        api: TwitchAPIProviding = TwitchAPIClient.shared,
        history: WatchHistoryStore = .shared,
        settings: SettingsStore = .shared,
        favorites: FavoritesLiveMonitor = .shared
    ) {
        self.mode = mode
        self.api = api
        self.history = history
        self.settings = settings
        self.favorites = favorites
        super.init(nibName: nil, bundle: nil)
        switch mode {
        case .top:
            title = String(localized: "Top")
            tabBarItem = UITabBarItem(title: String(localized: "Top"), image: UIImage(systemName: "chart.line.uptrend.xyaxis"), selectedImage: UIImage(systemName: "chart.line.uptrend.xyaxis"))
            streamsViewModel = StreamListViewModel(kind: .top, api: api)
        case .game(let category):
            title = category.name
            streamsViewModel = StreamListViewModel(kind: .game(id: category.id), api: api)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { gameTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setUpSegmentedControlIfNeeded()
        setUpCollectionView()
        keyboardFocus = ListKeyboardFocus(collectionView: collectionView)
        setUpDataSource()
        setUpEmptyState()
        bindStreams()
        bindHistory()
        bindSettings()
        bindFavorites()
        streamsViewModel.load()
        loadGamePage()
        foregroundRefresh.noteRefreshed()
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: TopViewController, _) in
            controller.reloadForWidthClass()
        }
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
        MidgarSignals.noteScreen("top")
        guard navigationController?.topViewController === self, presentedViewController == nil else { return }
        if !isFirstResponder { becomeFirstResponder() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        foregroundRefresh.listWillAppear()
        rest.returning(collectionView, with: transitionCoordinator)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard owesRecents else { return }
        owesRecents = false
        refreshForBackgroundChange()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        rest.leaving(collectionView)
        if isFirstResponder { resignFirstResponder() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateTitleView()
        widthWatch.invalidateIfNeeded(collectionView)
    }

    private var usesCards: Bool { StreamListLayout.usesCards(traitCollection) }

    /// Crossing between compact and regular width swaps rows for cards, so every cell is
    /// dequeued again from the other registration.
    private func reloadForWidthClass() {
        collectionView.collectionViewLayout.invalidateLayout()
        var snapshot = dataSource.snapshot()
        guard !snapshot.sectionIdentifiers.isEmpty else { return }
        snapshot.reloadSections(snapshot.sectionIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    #if DEBUG
    func showCategoriesForScreenshot() {
        guard mode == .top, isViewLoaded else { return }
        segmented.selectedSegmentIndex = 1
        segmentChanged()
    }

    func showStreamsForScreenshot() {
        guard mode == .top, isViewLoaded else { return }
        segmented.selectedSegmentIndex = 0
        segmentChanged()
    }

    /// Brings the list up to date as a return to the app does, then logs how many of the rows on screen lived through it.
    func refreshForScreenshot() {
        let before = Set(collectionView.visibleCells.map(ObjectIdentifier.init))
        reloadInPlace()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            let kept = self.collectionView.visibleCells.filter { before.contains(ObjectIdentifier($0)) }.count
            MidgarLog.info("Top refreshed: \(kept) of \(before.count) rows on screen kept their cell", category: .ui)
        }
    }

    /// Taps the stream at `index` in the list, through the same path a finger takes.
    func openStreamForScreenshot(at index: Int) {
        guard let section = dataSource.snapshot().indexOfSection(.main) else { return }
        collectionView(collectionView, didSelectItemAt: IndexPath(item: index, section: section))
    }
    #endif

    private func bindHistory() {
        guard mode == .top else { return }
        recentChannels = history.recent
        loadRecentAvatars()
        history.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] channels in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.recentChannels = channels
                    self.loadRecentAvatars()
                    self.showRecentsWhenCovered()
                }
            }
            .store(in: &cancellables)
    }

    private func bindSettings() {
        guard mode == .top else { return }
        settings.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.updateFavoritesItem()
                    self.refreshForBackgroundChange()
                }
            }
            .store(in: &cancellables)
    }

    private func bindFavorites() {
        guard mode == .top else { return }
        favorites.start()
        favorites.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.favoritesOnly else { return }
                    self.refreshForBackgroundChange()
                }
            }
            .store(in: &cancellables)
    }

    /// Redraws the list for a change the viewer did not make here: opening a channel writes watch history while the
    /// channel's page is being pushed, and an animated diff of every row lands in the frames that push owns.
    /// The channel just opened moves to the front of Recently Watched. The list waits until its page covers it, so the
    /// rows hold still under the picture growing out of them.
    private func showRecentsWhenCovered() {
        guard view.window != nil, let navigation = navigationController, navigation.topViewController !== self else {
            refreshForBackgroundChange()
            return
        }
        owesRecents = true
    }

    private func refreshForBackgroundChange() {
        guard !showingCategories else { return }
        applyStreams(streamsViewModel.currentStreams, animated: false)
    }

    private func loadRecentAvatars() {
        let missing = recentChannels.map(\.id).filter { avatars[$0] == nil }
        guard !missing.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            guard let users = try? await self.api.users(ids: missing) else { return }
            var changed = false
            for user in users {
                if let url = user.profileImageURL { self.avatars[user.id] = url; changed = true }
            }
            guard changed, !self.showingCategories else { return }
            self.reconfigureRecent()
        }
    }

    private func reconfigureRecent() {
        var snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.recent) else { return }
        snapshot.reconfigureItems(snapshot.itemIdentifiers(inSection: .recent))
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func scrollToTop() {
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
    }

    private func setUpSegmentedControlIfNeeded() {
        guard mode == .top else { return }
        segmented.selectedSegmentIndex = 0
        fitSegmentedControlInBar()
        segmented.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        navigationItem.titleView = titleBar
        navigationItem.rightBarButtonItem = favoritesItem
        updateFavoritesItem()
    }

    /// The switch shares the phone's bar with the sidebar, Settings and Search on one side and the
    /// favorites star on the other. Each half takes the width of its own word, the words stop
    /// growing past the standard text size as bar titles do, and a long press shows them large.
    private func fitSegmentedControlInBar() {
        segmented.apportionsSegmentWidthsByContent = true
        segmented.maximumContentSizeCategory = .large
        segmented.showsLargeContentViewer = true
        titleBar.widthChanged = { [weak self] given in
            self?.fitSegments(in: given)
        }
        measureSegmentWords()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: TopViewController, _) in
            controller.measureSegmentWords()
        }
    }

    /// Asks the bar for the width the two words need, whatever the switch shows now.
    private func measureSegmentWords() {
        labelSegments(symbols: false)
        segmentWordsWidth = segmented.intrinsicContentSize.width
        titleBar.preferredWidth = segmentWordsWidth
        fitSegments(in: titleBar.bounds.width)
    }

    /// When the bar gives the switch less than its words need (a 390-point phone with Search on
    /// the bar, or larger text growing the buttons beside it), each half shows its symbol instead
    /// of a truncated word and keeps its name for VoiceOver and the large content viewer.
    private func fitSegments(in given: CGFloat) {
        guard given > 0, segmentWordsWidth > 0 else { return }
        labelSegments(symbols: given < segmentWordsWidth - 0.5)
    }

    private func labelSegments(symbols: Bool) {
        guard symbols != showsSegmentSymbols else { return }
        showsSegmentSymbols = symbols
        for (index, segment) in Self.segments.enumerated() {
            if symbols {
                let image = UIImage(systemName: segment.symbol)
                image?.accessibilityLabel = segment.title
                segmented.setImage(image, forSegmentAt: index)
            } else {
                segmented.setTitle(segment.title, forSegmentAt: index)
            }
        }
    }

    private static var segments: [(title: String, symbol: String)] {
        [
            (String(localized: "Streams"), "dot.radiowaves.left.and.right"),
            (String(localized: "Categories"), "square.grid.2x2")
        ]
    }

    /// In book pose the fold lands where a centred title control would sit, so the bar takes the
    /// leading page's width and the control sits at its start.
    private func updateTitleView() {
        guard mode == .top else { return }
        titleBar.update(in: view)
    }

    private func updateFavoritesItem() {
        let isOn = favoritesOnly
        favoritesItem.image = UIImage(systemName: isOn ? "star.fill" : "star")
        favoritesItem.accessibilityLabel = isOn
            ? String(localized: "Show All Streams")
            : String(localized: "Show Only Favorites")
    }

    @objc private func toggleFavoritesOnly() {
        Haptics.selection()
        settings.update { $0.favoritesOnlyTop = !favoritesOnly }
        if favoritesOnly {
            favorites.refresh(force: false)
        }
        updateFavoritesItem()
        applyStreams(streamsViewModel.currentStreams)
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
    }

    private func makeStreamsLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            MainActor.assumeIsolated {
                switch self?.dataSource?.sectionIdentifier(for: sectionIndex) {
                case .recent: return Self.recentRailSection(environment: environment)
                case .game: return Self.gameBannerSection()
                default: break
                }
                return StreamListLayout.streamsSection(environment: environment, fold: StreamListLayout.foldGrid(in: self?.collectionView))
            }
        }
    }

    private static func gameBannerSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(132))
        let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
        section.contentInsetsReference = .layoutMargins
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0)
        return section
    }

    /// Starts the game's page loading behind its stream list, so the banner fills in and the page opens complete.
    private func loadGamePage() {
        guard case .game(let category) = mode else { return }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "info.circle"),
            primaryAction: UIAction(title: String(localized: "About this game")) { [weak self] _ in self?.openGamePage() }
        )
        gamePage = GamePageData(category: category)
        gameTask = Task { [weak self] in
            await DetailLoader.shared.loadGame(category) { [weak self] data in
                guard let self else { return }
                self.gamePage = data
                guard !self.showingCategories, var snapshot = self.dataSource?.snapshot(), snapshot.indexOfItem(.gameBanner) != nil else { return }
                snapshot.reconfigureItems([.gameBanner])
                self.dataSource.apply(snapshot, animatingDifferences: false)
            }
        }
    }

    private func openGamePage() {
        guard case .game(let category) = mode else { return }
        Haptics.selection()
        navigationController?.pushViewController(GameDetailViewController(category: category), animated: true)
    }

    private static func recentRailSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        if StreamListLayout.usesCards(environment.traitCollection) || OrientationCoordinator.isSideways(environment.traitCollection) {
            return recentScrollingRail(environment: environment)
        }
        return recentWrappingRows()
    }

    /// A phone-shaped window shows the whole recently-watched list as two rows that fit its width,
    /// so no shortcut sits under the vertical bar. It spans the same width as the stream rows below,
    /// so its header lines up with theirs.
    private static func recentWrappingRows() -> NSCollectionLayoutSection {
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(0.25), heightDimension: .absolute(86)))
        let row = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(86)),
            repeatingSubitem: item, count: 4)
        let group = NSCollectionLayoutGroup.vertical(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(172)),
            repeatingSubitem: row, count: 2)
        group.interItemSpacing = .fixed(0)
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0)
        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(28)),
            elementKind: SectionHeaderView.elementKind, alignment: .top)
        section.boundarySupplementaryItems = [header]
        return section
    }

    private static func recentScrollingRail(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0)))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(84), heightDimension: .absolute(86)),
            subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 14
        section.orthogonalScrollingBehavior = .continuous
        section.contentInsetsReference = .layoutMargins
        section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 12, trailing: 0)
        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(28)),
            elementKind: SectionHeaderView.elementKind, alignment: .top)
        section.boundarySupplementaryItems = [header]
        return section
    }

    private func setUpCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeStreamsLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.runsUnderSideBars()
        collectionView.preservesSuperviewLayoutMargins = true
        Fold.invalidateLayout(of: collectionView)
        collectionView.delegate = self
        collectionView.dragDelegate = self
        collectionView.prefetchDataSource = self
        collectionView.refreshControl = refreshControl
        refreshControl.tintColor = Theme.accent
        refreshControl.addTarget(self, action: #selector(refresh), for: .valueChanged)
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func setUpDataSource() {
        let streamRegistration = UICollectionView.CellRegistration<StreamCell, LiveStream> { [weak self] cell, _, stream in
            let avatar = self?.favoritesOnly == true
                ? self?.favorites.avatars[stream.userID]
                : self?.streamsViewModel.avatarURL(for: stream.userID)
            cell.configure(with: stream, avatarURL: avatar)
        }
        let cardRegistration = UICollectionView.CellRegistration<StreamCardCell, LiveStream> { [weak self] cell, _, stream in
            let avatar = self?.favoritesOnly == true
                ? self?.favorites.avatars[stream.userID]
                : self?.streamsViewModel.avatarURL(for: stream.userID)
            cell.configure(with: stream, avatarURL: avatar)
        }
        let categoryRegistration = UICollectionView.CellRegistration<CategoryCell, GameCategory> { cell, _, category in
            cell.configure(with: category)
        }
        let recentRegistration = UICollectionView.CellRegistration<RecentChannelCell, WatchedChannel> { [weak self] cell, _, channel in
            cell.configure(with: channel, avatarURL: self?.avatars[channel.id])
        }
        let bannerRegistration = UICollectionView.CellRegistration<GameBannerCell, GamePageData> { cell, _, data in
            cell.configure(with: data)
        }
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .gameBanner:
                guard let data = self?.gamePage else { return nil }
                return collectionView.dequeueConfiguredReusableCell(using: bannerRegistration, for: indexPath, item: data)
            case .stream(let id):
                guard let stream = self?.book[id] else { return nil }
                if StreamListLayout.usesCards(self?.traitCollection ?? collectionView.traitCollection) {
                    return collectionView.dequeueConfiguredReusableCell(using: cardRegistration, for: indexPath, item: stream)
                }
                return collectionView.dequeueConfiguredReusableCell(using: streamRegistration, for: indexPath, item: stream)
            case .category(let category):
                return collectionView.dequeueConfiguredReusableCell(using: categoryRegistration, for: indexPath, item: category)
            case .recentChannel(let channel):
                return collectionView.dequeueConfiguredReusableCell(using: recentRegistration, for: indexPath, item: channel)
            }
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<SectionHeaderView>(elementKind: SectionHeaderView.elementKind) { [weak self] view, _, _ in
            view.configure(
                title: String(localized: "Recently Watched"),
                alignsWithMargins: self?.usesCards ?? false
            )
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
    }

    private func setUpEmptyState() {
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        emptyView.isHidden = true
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
        loadingIndicator.startAnimating()
    }

    private var hasContent: Bool {
        !streamsViewModel.currentStreams.isEmpty
    }

    private func bindStreams() {
        streamsViewModel.streamsSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] streams in
                MainActor.assumeIsolated {
                    guard let self, !self.showingCategories else { return }
                    self.applyStreams(streams)
                }
            }
            .store(in: &cancellables)
        streamsViewModel.loadingSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] loading in
                MainActor.assumeIsolated {
                    guard let self, !self.showingCategories else { return }
                    if loading {
                        if !self.hasContent {
                            self.emptyView.isHidden = true
                            self.loadingIndicator.startAnimating()
                        }
                    } else {
                        self.loadingIndicator.stopAnimating()
                        self.refreshControl.endRefreshing()
                    }
                }
            }
            .store(in: &cancellables)
        streamsViewModel.errorSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                MainActor.assumeIsolated {
                    guard let self, !self.showingCategories else { return }
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    if !self.hasContent {
                        self.emptyView.setMessage(message)
                        self.emptyView.onRetry = { [weak self] in self?.streamsViewModel.load() }
                        self.emptyView.isHidden = false
                    }
                }
            }
            .store(in: &cancellables)
        streamsViewModel.avatarsSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.reconfigureStreamAvatars() }
            }
            .store(in: &cancellables)
    }

    /// Redraws the rows on screen when a chunk of avatars lands. A row reads its avatar when it is configured, so rows
    /// off screen pick theirs up as they scroll in and do not need redrawing now.
    private func reconfigureStreamAvatars() {
        guard !showingCategories else { return }
        var snapshot = dataSource.snapshot()
        let visible = collectionView.indexPathsForVisibleItems
            .compactMap { dataSource.itemIdentifier(for: $0) }
            .filter { if case .stream = $0 { return true } else { return false } }
        guard !visible.isEmpty else { return }
        snapshot.reconfigureItems(visible)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func applyStreams(_ streams: [LiveStream], animated: Bool = true) {
        #if DEBUG
        let streams = ScreenshotHarness.isPosing ? streams.filter(ScreenshotHarness.suitsStoreShot) : streams
        #endif
        let displayed = favoritesOnly ? favorites.liveStreams : streams
        loadingIndicator.stopAnimating()
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if gamePage != nil {
            snapshot.appendSections([.game])
            snapshot.appendItems([.gameBanner], toSection: .game)
        }
        if showsRecentRail, !recentChannels.isEmpty {
            snapshot.appendSections([.recent])
            snapshot.appendItems(recentChannels.map(Item.recentChannel), toSection: .recent)
        }
        snapshot.appendSections([.main])
        let taken = book.take(displayed)
        snapshot.appendItems(taken.order.map(Item.stream), toSection: .main)
        snapshot.reconfigureItems(snapshot.reconfigurableItems(since: dataSource.snapshot()).filter { item in
            guard case .stream(let id) = item else { return false }
            return taken.changed.contains(id)
        })
        dataSource.apply(snapshot, animatingDifferences: animated)
        keyboardFocus?.refresh()
        emptyView.setMessage(favoritesOnly
            ? String(localized: "No favorites are live right now. Tap the star on a channel to add it here.")
            : Self.emptyStreamsMessage)
        emptyView.onRetry = nil
        emptyView.isHidden = !displayed.isEmpty
    }

    private func applyCategories(animated: Bool = true) {
        #if DEBUG
        let categories = ScreenshotHarness.isPosing ? categories.filter(ScreenshotHarness.suitsStoreShot) : categories
        #endif
        loadingIndicator.stopAnimating()
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.main])
        snapshot.appendItems(categories.map(Item.category), toSection: .main)
        dataSource.apply(snapshot, animatingDifferences: animated)
        keyboardFocus?.refresh()
        emptyView.setMessage(Self.emptyCategoriesMessage)
        emptyView.onRetry = nil
        emptyView.isHidden = !categories.isEmpty
    }

    /// Streams and categories trade places with a short fade, since their rows have nothing in common to move between.
    private func crossfadeList() {
        guard view.window != nil else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        collectionView.layer.add(fade, forKey: "embr.segment")
    }

    @objc private func segmentChanged() {
        Haptics.selection()
        keyboardFocus?.clear()
        showingCategories = segmented.selectedSegmentIndex == 1
        crossfadeList()
        if showingCategories {
            collectionView.setCollectionViewLayout(
                StreamListLayout.categoriesLayout { [weak self] in StreamListLayout.foldGrid(in: self?.collectionView) }, animated: false)
            if categories.isEmpty { loadCategories(replacing: true) } else { applyCategories(animated: false) }
        } else {
            collectionView.setCollectionViewLayout(makeStreamsLayout(), animated: false)
            applyStreams(streamsViewModel.currentStreams, animated: false)
        }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    @objc private func refresh() {
        Haptics.selection()
        if showingCategories {
            loadCategories(replacing: true)
        } else {
            streamsViewModel.load()
        }
        foregroundRefresh.noteRefreshed()
    }

    /// Brings the streams, and the categories once they have loaded, up to date on a return to the app, without the
    /// spinner or haptic of a pull and without cutting short a list scrolled down.
    private func reloadInPlace() {
        streamsViewModel.refresh()
        guard !categories.isEmpty else { return }
        loadCategories(replacing: true, count: min(Self.largestCategoryPage, max(Self.categoryPageSize, categories.count)))
    }

    /// The categories and their cursor change only when a page arrives, so a reload that fails leaves the list scrolling
    /// on from where it was.
    private func loadCategories(replacing: Bool, count: Int = TopViewController.categoryPageSize) {
        guard !categoryLoading, replacing || categoryHasMore else { return }
        categoryLoading = true
        if showingCategories, categories.isEmpty {
            emptyView.isHidden = true
            loadingIndicator.startAnimating()
        }
        categoryTask?.cancel()
        categoryTask = Task { [weak self] in
            guard let self else { return }
            defer { self.categoryLoading = false; self.refreshControl.endRefreshing() }
            do {
                let page = try await self.api.topCategories(after: replacing ? nil : self.categoryCursor, first: count)
                if Task.isCancelled { return }
                self.categoryCursor = page.cursor
                self.categoryHasMore = page.cursor != nil
                if replacing {
                    self.categories = page.items
                } else {
                    let known = Set(self.categories.map(\.id))
                    self.categories.append(contentsOf: page.items.filter { !known.contains($0.id) })
                }
                if self.showingCategories { self.applyCategories() }
            } catch {
                if Task.isCancelled { return }
                MidgarLog.notice("Top categories load failed: \(error)", category: .api)
                guard self.showingCategories, self.categories.isEmpty else { return }
                self.loadingIndicator.stopAnimating()
                self.emptyView.setMessage(String(localized: "Couldn't load categories."))
                self.emptyView.onRetry = { [weak self] in self?.loadCategories(replacing: true) }
                self.emptyView.isHidden = false
            }
        }
    }
}

extension TopViewController: UICollectionViewDelegate {
    private func picture(of item: Item) -> UIImageView? {
        StreamOpening.picture(at: dataSource.indexPath(for: item), in: collectionView)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        Haptics.selection()
        switch item {
        case .gameBanner:
            openGamePage()
        case .stream(let id):
            guard let stream = book[id] else { return }
            StreamOpening.open(StreamRouting.channel(from: stream), from: self) { [weak self] in self?.picture(of: item) }
        case .category(let category):
            navigationController?.pushViewController(TopViewController(mode: .game(category), api: api), animated: true)
        case .recentChannel(let channel):
            navigationController?.pushViewController(ChannelViewController(channel: StreamRouting.channel(from: channel)), animated: true)
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .stream(let id):
            guard let stream = book[id] else { return nil }
            return ChannelActions.configuration(login: stream.userLogin, broadcasterID: stream.userID, name: stream.userName, from: self)
        case .recentChannel(let channel):
            let remove = UIAction(
                title: String(localized: "Remove from Recently Watched"),
                image: UIImage(systemName: "clock.badge.xmark"),
                attributes: .destructive
            ) { _ in
                WatchHistoryStore.shared.remove(id: channel.id)
            }
            return ChannelActions.configuration(
                login: channel.login,
                broadcasterID: channel.id,
                name: channel.displayName,
                from: self,
                extraActions: [remove]
            )
        default:
            return nil
        }
    }
}

extension TopViewController: UICollectionViewDragDelegate {
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: any UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .stream(let id):
            guard let stream = book[id] else { return [] }
            return ChannelActions.dragItems(id: stream.userID, login: stream.userLogin, name: stream.userName)
        case .recentChannel(let channel):
            return ChannelActions.dragItems(id: channel.id, login: channel.login, name: channel.displayName)
        default:
            return []
        }
    }
}

extension TopViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let mainItems = indexPaths.filter { dataSource.sectionIdentifier(for: $0.section) == .main }
        guard let max = mainItems.map(\.item).max() else { return }
        let count = dataSource.snapshot().numberOfItems(inSection: .main)
        guard max >= count - 6 else { return }
        if showingCategories {
            loadCategories(replacing: false)
        } else {
            streamsViewModel.loadMore()
        }
    }
}
