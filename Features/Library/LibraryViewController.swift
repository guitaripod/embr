import UIKit
import Combine
import EmbrCore
import MidgarCore

/// The Library: what the viewer keeps from Twitch in one room. Past broadcasts left part way through lead, to
/// continue where they stopped; then each favorite's newest broadcast from the last week; then the saved clips, which
/// narrow to a channel, sort four ways and play as a feed of their own, in order or shuffled; then the broadcasts kept to
/// watch later. A search in the bar reads every saved clip and video. It needs no account and follows the viewer across
/// their devices through iCloud.
@MainActor
final class LibraryViewController: UIViewController {
    enum Section: Hashable { case continueWatching, fresh, clipChannels, clips, watchLater }

    struct Chip: Hashable {
        let channelID: String?
        let name: String
        let count: Int
        let chosen: Bool
    }

    enum Item: Hashable {
        case progress(VideoProgress)
        case fresh(VideoOnDemand)
        case chip(Chip)
        case clip(SavedClip)
        case video(SavedVideo)
    }

    let library: LibraryStore
    let fresh: LibraryFreshModel
    private let favorites: FavoritesStore
    var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var keyboardFocus: ListKeyboardFocus?
    private let widthWatch = LayoutWidthWatch()
    private let searchController = UISearchController(searchResultsController: nil)
    private let emptyView = EmptyStateView(
        symbol: "books.vertical",
        message: String(localized: "Star a clip to keep it here, and keep past broadcasts to watch later. A broadcast you leave part way through waits here too, on every device you use.", comment: "Library, empty")
    )
    private let noMatchView = EmptyStateView(
        symbol: "magnifyingglass",
        message: String(localized: "Nothing in your Library matches.", comment: "Library search with no results")
    )
    private var cancellables = Set<AnyCancellable>()

    var query = ""
    var chosenChannelID: String?
    var clipOrder: SavedClipOrder {
        didSet { Self.storeOrder(clipOrder) }
    }
    /// The clips as the shelf shows them now: in the chosen order, narrowed to the chosen channel and the search.
    private(set) var shownClips: [SavedClip] = []

    private static let orderKey = "library.clipOrder"

    init(library: LibraryStore = .shared, fresh: LibraryFreshModel = .shared, favorites: FavoritesStore = .shared) {
        self.library = library
        self.fresh = fresh
        self.favorites = favorites
        clipOrder = Self.storedOrder()
        super.init(nibName: nil, bundle: nil)
        title = EmbrSidebarOutline.title(of: .library)
        tabBarItem = UITabBarItem(
            title: EmbrSidebarOutline.title(of: .library),
            image: UIImage(systemName: EmbrSidebarOutline.symbol(of: .library)),
            selectedImage: UIImage(systemName: EmbrSidebarOutline.selectedSymbol(of: .library))
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        navigationItem.largeTitleDisplayMode = .automatic
        setUpSearch()
        setUpCollectionView()
        keyboardFocus = ListKeyboardFocus(collectionView: collectionView)
        setUpDataSource()
        setUpStates()
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: LibraryViewController, _) in
            controller.collectionView.collectionViewLayout.invalidateLayout()
            controller.render(animated: false)
        }
        bind()
        render(animated: false)
        Task { [weak self] in
            await self?.library.load()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        fresh.refresh()
        render(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("library", feature: true)
        guard navigationController?.topViewController === self, presentedViewController == nil else { return }
        if !isFirstResponder, !searchController.isActive { becomeFirstResponder() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isFirstResponder { resignFirstResponder() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        widthWatch.invalidateIfNeeded(collectionView)
    }

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + ListKeyboardFocus.keyCommands(action: #selector(keyboardFocusCommand(_:)))
    }

    @objc private func keyboardFocusCommand(_ command: UIKeyCommand) {
        keyboardFocus?.handle(command)
    }

    func scrollToTop() {
        guard collectionView.numberOfSections > 0 else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
    }

    private func bind() {
        library.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated {
                    self?.fresh.arrange()
                    self?.render(animated: true)
                }
            }
            .store(in: &cancellables)
        fresh.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.render(animated: true) } }
            .store(in: &cancellables)
        favorites.changes
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.view.window != nil else { return }
                    self.fresh.refresh()
                }
            }
            .store(in: &cancellables)
    }

    private func setUpSearch() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = String(localized: "Search Your Library", comment: "Library search field")
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = true
        definesPresentationContext = true
    }

    private func setUpCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.runsUnderSideBars()
        collectionView.preservesSuperviewLayoutMargins = true
        collectionView.keyboardDismissMode = .onDrag
        Fold.invalidateLayout(of: collectionView)
        collectionView.delegate = self
        let refresh = UIRefreshControl()
        refresh.tintColor = Theme.accent
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            self?.fresh.refresh(force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { refresh?.endRefreshing() }
        }, for: .valueChanged)
        collectionView.refreshControl = refresh
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setUpStates() {
        for state in [emptyView, noMatchView] {
            state.translatesAutoresizingMaskIntoConstraints = false
            state.isHidden = true
            view.addSubview(state)
            NSLayoutConstraint.activate([
                state.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
                state.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
                state.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
                state.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
                state.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
            ])
        }
    }

    private func setUpDataSource() {
        let cardRegistration = UICollectionView.CellRegistration<LibraryMediaCell, Item> { [weak self] cell, _, item in
            guard let model = self?.card(for: item) else { return }
            cell.configure(model)
        }
        let chipRegistration = UICollectionView.CellRegistration<LibraryChipCell, Chip> { cell, _, chip in
            cell.configure(title: chip.name, count: chip.count, chosen: chip.chosen)
        }
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { collectionView, indexPath, item in
            if case .chip(let chip) = item {
                return collectionView.dequeueConfiguredReusableCell(using: chipRegistration, for: indexPath, item: chip)
            }
            return collectionView.dequeueConfiguredReusableCell(using: cardRegistration, for: indexPath, item: item)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<LibraryHeaderView>(elementKind: LibraryHeaderView.elementKind) { [weak self] header, _, indexPath in
            guard let self, let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            self.configure(header, for: section)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
    }

    /// Builds what the page shows from the Library as it is now.
    func render(animated: Bool) {
        guard dataSource != nil else { return }
        let searching = !SearchText.normalized(query).isEmpty
        let channels = LibraryShelf.channels(library.clips)
        if let chosen = chosenChannelID, !channels.contains(where: { $0.id == chosen }) { chosenChannelID = nil }
        shownClips = LibraryShelf.clips(library.clips, order: clipOrder, channelID: chosenChannelID, query: query)
        let videos = LibraryShelf.videos(library.videos, query: query)
        let continuing = searching ? [] : library.continueWatching
        let freshVideos = searching ? [] : fresh.videos
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !continuing.isEmpty {
            snapshot.appendSections([.continueWatching])
            snapshot.appendItems(continuing.map(Item.progress), toSection: .continueWatching)
        }
        if !freshVideos.isEmpty {
            snapshot.appendSections([.fresh])
            snapshot.appendItems(freshVideos.map(Item.fresh), toSection: .fresh)
        }
        if channels.count > 1, !searching {
            snapshot.appendSections([.clipChannels])
            let all = Chip(channelID: nil, name: String(localized: "All", comment: "Library filter: every channel"), count: library.clips.count, chosen: chosenChannelID == nil)
            let chips = channels.map { Chip(channelID: $0.id, name: $0.name, count: $0.count, chosen: $0.id == chosenChannelID) }
            snapshot.appendItems(([all] + chips).map(Item.chip), toSection: .clipChannels)
        }
        if !shownClips.isEmpty {
            snapshot.appendSections([.clips])
            snapshot.appendItems(shownClips.map(Item.clip), toSection: .clips)
        }
        if !videos.isEmpty {
            snapshot.appendSections([.watchLater])
            snapshot.appendItems(videos.map(Item.video), toSection: .watchLater)
        }
        dataSource.apply(snapshot, animatingDifferences: animated && view.window != nil && !Motion.reduced)
        refreshHeaders()
        keyboardFocus?.refresh()
        let empty = snapshot.numberOfItems == 0
        emptyView.isHidden = !(empty && !searching)
        noMatchView.isHidden = !(empty && searching)
        configureEmptyAction()
        offerSearch(!library.clips.isEmpty || !library.videos.isEmpty || !library.continueWatching.isEmpty)
    }

    /// Shows the search field only while there is something to search, as an empty Library has nothing to find.
    private func offerSearch(_ offered: Bool) {
        guard offered != (navigationItem.searchController != nil), !searchController.isActive else { return }
        navigationItem.searchController = offered ? searchController : nil
    }

    /// A shelf's header shows counts and buttons that change without its items changing, so the visible ones are set
    /// again after every render.
    private func refreshHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: LibraryHeaderView.elementKind) {
            guard let header = collectionView.supplementaryView(forElementKind: LibraryHeaderView.elementKind, at: indexPath) as? LibraryHeaderView,
                  let section = dataSource.sectionIdentifier(for: indexPath.section) else { continue }
            configure(header, for: section)
        }
    }

    private func configureEmptyAction() {
        guard let root = tabBarController as? RootTabBarController, root.canSelect(.clips), root.isLoggedIn else {
            emptyView.hideAction()
            return
        }
        emptyView.setAction(title: String(localized: "Find Clips to Save", comment: "Library, empty: opens the Clips room"), footnote: nil) { [weak root] in
            root?.select(.clips)
        }
    }

    private func card(for item: Item) -> LibraryCardModel? {
        switch item {
        case .progress(let entry):
            let left = LibraryActions.remaining(VideoResume.remaining(position: entry.position, duration: entry.duration))
            return LibraryCardModel(
                thumbnail: MediaRowCell.thumbnailURL(entry.video.thumbnailURLTemplate, width: 640, height: 360),
                title: entry.video.title, meta: "\(entry.video.userName) · \(left)", badge: MediaRowCell.duration(entry.duration),
                tag: nil, progress: entry.fraction,
                spokenLabel: "\(entry.video.title), \(entry.video.userName), \(left)")
        case .fresh(let video):
            let when = MediaRowCell.relative(video.publishedAt)
            return LibraryCardModel(
                thumbnail: MediaRowCell.thumbnailURL(video.thumbnailURLTemplate, width: 640, height: 360),
                title: video.title, meta: "\(video.userName) · \(when)", badge: MediaRowCell.duration(Double(video.durationSeconds)),
                tag: String(localized: "NEW", comment: "Tag on a favorite's newest broadcast in the Library"), progress: nil,
                spokenLabel: String(localized: "New from \(video.userName): \(video.title), \(when)", comment: "Library, spoken"))
        case .clip(let saved):
            let clip = saved.clip
            return LibraryCardModel(
                thumbnail: clip.thumbnailURL, title: clip.title,
                meta: "\(clip.broadcasterName) · \(MediaRowCell.views(clip.viewCount))", badge: MediaRowCell.duration(clip.duration),
                tag: nil, progress: nil,
                spokenLabel: "\(clip.title), \(clip.broadcasterName), \(MediaRowCell.views(clip.viewCount))")
        case .video(let saved):
            let video = saved.video
            let progress = library.progress[video.id].flatMap { $0.isFinished || $0.position < VideoResume.minimumWatched ? nil : $0.fraction }
            return LibraryCardModel(
                thumbnail: MediaRowCell.thumbnailURL(video.thumbnailURLTemplate, width: 640, height: 360),
                title: video.title, meta: "\(video.userName) · \(MediaRowCell.relative(video.publishedAt))",
                badge: MediaRowCell.duration(Double(video.durationSeconds)), tag: nil, progress: progress,
                spokenLabel: "\(video.title), \(video.userName), \(MediaRowCell.relative(video.publishedAt))")
        case .chip:
            return nil
        }
    }

    private func configure(_ header: LibraryHeaderView, for section: Section) {
        switch section {
        case .continueWatching:
            header.configure(title: String(localized: "Continue Watching", comment: "Library shelf"), count: nil, buttons: [], alignsWithMargins: true)
        case .fresh:
            header.configure(title: String(localized: "New from Favorites", comment: "Library shelf"), count: nil, buttons: [], alignsWithMargins: true)
        case .clipChannels, .clips:
            header.configure(
                title: String(localized: "Saved Clips", comment: "Library shelf"),
                count: shownClips.count,
                buttons: clipButtons(), alignsWithMargins: true)
        case .watchLater:
            header.configure(title: String(localized: "Watch Later", comment: "Library shelf"), count: dataSource.snapshot().numberOfItems(inSection: .watchLater), buttons: [], alignsWithMargins: true)
        }
    }

    private func clipButtons() -> [UIButton] {
        guard !shownClips.isEmpty else { return [] }
        let play = LibraryHeaderView.pill(title: String(localized: "Play", comment: "Library: plays the saved clips as a feed"), symbol: "play.fill") { [weak self] in
            self?.playClips(from: 0, shuffled: false)
        }
        play.accessibilityLabel = String(localized: "Play All", comment: "Library: plays the saved clips as a feed, spoken")
        let shuffle = LibraryHeaderView.button(symbol: "shuffle", label: String(localized: "Shuffle", comment: "Library: plays the saved clips shuffled")) { [weak self] in
            self?.playClips(from: 0, shuffled: true)
        }
        let order = LibraryHeaderView.button(
            symbol: "arrow.up.arrow.down", label: String(localized: "Sort Clips", comment: "Library: sort menu"), menu: orderMenu())
        return [play, shuffle, order]
    }

    private func orderMenu() -> UIMenu {
        let actions = SavedClipOrder.allCases.map { order in
            UIAction(title: Self.title(of: order), image: UIImage(systemName: Self.symbol(of: order)), state: order == clipOrder ? .on : .off) { [weak self] _ in
                guard let self, self.clipOrder != order else { return }
                self.clipOrder = order
                Haptics.selection()
                self.render(animated: true)
            }
        }
        return UIMenu(title: String(localized: "Sort Clips", comment: "Library: sort menu"), options: .singleSelection, children: actions)
    }

    static func title(of order: SavedClipOrder) -> String {
        switch order {
        case .recentlySaved: return String(localized: "Recently Saved", comment: "Library clip order")
        case .mostViewed: return String(localized: "Most Viewed", comment: "Library clip order")
        case .newest: return String(localized: "Newest Clips", comment: "Library clip order")
        case .longest: return String(localized: "Longest", comment: "Library clip order")
        }
    }

    private static func symbol(of order: SavedClipOrder) -> String {
        switch order {
        case .recentlySaved: return "star"
        case .mostViewed: return "eye"
        case .newest: return "calendar"
        case .longest: return "timer"
        }
    }

    private static func storedOrder() -> SavedClipOrder {
        UserDefaults.standard.string(forKey: orderKey).flatMap(SavedClipOrder.init(rawValue:)) ?? .recentlySaved
    }

    private static func storeOrder(_ order: SavedClipOrder) {
        UserDefaults.standard.set(order.rawValue, forKey: orderKey)
    }
}

#if DEBUG
extension LibraryViewController {
    /// Poses the page for a capture: a search typed into the bar and a channel chosen among the chips.
    func poseForScreenshot(query: String?, channelIndex: Int?) {
        if let query {
            navigationItem.searchController?.isActive = true
            navigationItem.searchController?.searchBar.text = query
            self.query = query
        }
        if let channelIndex {
            let channels = LibraryShelf.channels(library.clips)
            if channels.indices.contains(channelIndex) { chosenChannelID = channels[channelIndex].id }
        }
        render(animated: false)
    }

    var firstContinueVideo: VideoOnDemand? { library.continueWatching.first?.video }
}
#endif

extension LibraryViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        guard text != query else { return }
        query = text
        render(animated: false)
    }
}
