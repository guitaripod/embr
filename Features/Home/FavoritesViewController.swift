import UIKit
import Combine
import EmbrCore

/// The channels starred in Embr: the hearth on top, every favorite in one fire, then the live ones as stream cards
/// and the rest as a list. Unlike Following it needs no Twitch account, so it is the one personal list a guest has.
@MainActor
final class FavoritesViewController: UIViewController {
    private enum Section: Hashable { case hearth, fresh, live, offline }
    private enum Item: Hashable {
        case hearth
        case stream(String, fresh: Bool)
        case channel(FavoriteChannel)
    }

    private let rest = ListRest()
    private let favorites: FavoritesStore
    private let monitor: FavoritesLiveMonitor

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var keyboardFocus: ListKeyboardFocus?
    private let refreshControl = UIRefreshControl()
    private let emptyView = EmptyStateView(
        symbol: "star",
        message: String(localized: "Tap the star on any channel, or press and hold a stream, to keep it here. No account needed.")
    )
    private let loadingIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.hidesWhenStopped = true
        indicator.color = Theme.secondaryText
        return indicator
    }()
    private var cancellables = Set<AnyCancellable>()
    private let widthWatch = LayoutWidthWatch()
    private let hearth = HearthView()
    private var book = StreamBook()
    private var hearthHeight: CGFloat = 280
    private var emptyCenter: NSLayoutConstraint?
    private var loadingCenter: NSLayoutConstraint?
    private var refreshTimer: Timer?
    #if DEBUG
    private var posedLive: [String: LiveStream] = [:]
    #endif

    /// How often the page asks which favorites are live while it is on screen, so one that goes live catches fire in
    /// front of the viewer.
    private static let refreshWhileOpen: TimeInterval = 75

    init(favorites: FavoritesStore = .shared, monitor: FavoritesLiveMonitor = .shared) {
        self.favorites = favorites
        self.monitor = monitor
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Favorites")
        tabBarItem = UITabBarItem(
            title: String(localized: "Favorites"),
            image: UIImage(systemName: "star"),
            selectedImage: UIImage(systemName: "star.fill")
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        navigationItem.largeTitleDisplayMode = .automatic
        setUpCollectionView()
        keyboardFocus = ListKeyboardFocus(collectionView: collectionView)
        setUpDataSource()
        setUpHearth()
        setUpStates()
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: FavoritesViewController, _) in
            controller.reloadForWidthClass()
        }
        bind()
        render()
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
        guard navigationController?.topViewController === self, presentedViewController == nil else { return }
        if !isFirstResponder { becomeFirstResponder() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        rest.returning(collectionView, with: transitionCoordinator)
        monitor.refresh(force: false)
        startRefreshing()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        rest.leaving(collectionView)
        if isFirstResponder { resignFirstResponder() }
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        widthWatch.invalidateIfNeeded(collectionView)
        hearth.rise = collectionView.adjustedContentInset.top
        hearth.sides = (collectionView.frame.minX, view.bounds.width - collectionView.frame.maxX)
        updateHearthHeight()
        updateHearthSight()
    }

    /// Asks again which favorites are live every 75 seconds while the page is open. The monitor itself never asks
    /// more than once a minute.
    private func startRefreshing() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: Self.refreshWhileOpen, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.monitor.refresh(force: false) }
        }
        refreshTimer?.tolerance = 5
    }

    isolated deinit {
        refreshTimer?.invalidate()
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

    func scrollToTop() {
        guard collectionView.numberOfSections > 0 else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
    }

    private func bind() {
        monitor.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated { self?.render() }
            }
            .store(in: &cancellables)
        favorites.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            }
            .store(in: &cancellables)
    }

    private func setUpCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.runsUnderSideBars()
        collectionView.preservesSuperviewLayoutMargins = true
        Fold.invalidateLayout(of: collectionView)
        collectionView.delegate = self
        collectionView.dragDelegate = self
        collectionView.refreshControl = refreshControl
        refreshControl.tintColor = Theme.accent
        refreshControl.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            MainActor.assumeIsolated {
                switch self?.dataSource?.sectionIdentifier(for: sectionIndex) {
                case .hearth:
                    return Self.hearthSection(height: self?.hearthHeight ?? 280)
                case .offline:
                    return Self.offlineSection(environment: environment, fold: self?.foldGrid)
                case .fresh:
                    return Self.freshSection(environment: environment)
                case .live, .none:
                    return Self.liveSection(environment: environment, fold: self?.foldGrid)
                }
            }
        }
    }

    private static func headerItem(_ traits: UITraitCollection) -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(StreamListLayout.headerHeight(traits))),
            elementKind: SectionHeaderView.elementKind, alignment: .top)
    }

    private var foldGrid: FoldGrid? { StreamListLayout.foldGrid(in: collectionView) }

    private static func liveSection(environment: NSCollectionLayoutEnvironment, fold: FoldGrid?) -> NSCollectionLayoutSection {
        let section = StreamListLayout.streamsSection(environment: environment, fold: fold)
        let cards = StreamListLayout.usesCards(environment.traitCollection)
        section.contentInsets.top = 6
        section.contentInsets.bottom = cards ? 24 : 10
        StreamListLayout.attachHeader(headerItem(environment.traitCollection), to: section)
        return section
    }

    private static func hearthSection(height: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsetsReference = .none
        return section
    }

    /// The hearth's height for the page's size: most of a phone's width upright, a short band on a phone held
    /// sideways, and on an iPad a share of the page that leaves the live cards in the first screenful.
    private static func hearthHeight(width: CGFloat, visibleHeight: CGFloat, traits: UITraitCollection) -> CGFloat {
        if traits.verticalSizeClass == .compact {
            return min(max(visibleHeight * 0.62, 190), 250)
        }
        if traits.horizontalSizeClass == .regular, width > 600 {
            return min(max(min(width * 0.34, visibleHeight * 0.44), 300), 430)
        }
        return min(max(width * 0.8, 250), 340)
    }

    private func updateHearthHeight() {
        let insets = collectionView.adjustedContentInset
        let visible = collectionView.bounds.height - insets.top - insets.bottom
        let height = Self.hearthHeight(width: collectionView.bounds.width, visibleHeight: visible, traits: traitCollection).rounded()
        guard abs(height - hearthHeight) > 0.5 else { return }
        hearthHeight = height
        emptyCenter?.constant = hearth.isRunning ? height / 2 : 0
        loadingCenter?.constant = hearth.isRunning ? height / 2 : 0
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// The hearth holds its last frame once it has scrolled up behind the navigation bar, and its fire stretches up into
    /// the room a pull down opens above it.
    private func updateHearthSight() {
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        hearth.isOutOfSight = hearthHeight < visibleTop + 1
        hearth.pull = max(-visibleTop, 0)
    }

    /// The favorites that went live within the hour, as big cards on a rail above the rest.
    private static func freshSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let section = StreamListLayout.spotlightRail(environment: environment)
        StreamListLayout.attachHeader(headerItem(environment.traitCollection), to: section)
        return section
    }

    private static func offlineSection(environment: NSCollectionLayoutEnvironment, fold: FoldGrid?) -> NSCollectionLayoutSection {
        let section = StreamListLayout.channelRowsSection(environment: environment, estimatedHeight: 56, fold: fold)
        section.contentInsets.top = 4
        section.contentInsets.bottom = 16
        StreamListLayout.attachHeader(headerItem(environment.traitCollection), to: section)
        return section
    }

    private func setUpHearth() {
        hearth.onOpen = { [weak self] entry in
            self?.open(entry)
        }
        hearth.menu = { [weak self] entry in
            guard let self else { return nil }
            let open = UIAction(title: String(localized: "Open Channel"), image: UIImage(systemName: "play.tv")) { [weak self] _ in
                self?.open(entry)
            }
            let actions = ChannelActions.menu(login: entry.login, broadcasterID: entry.id, name: entry.name, from: self)
            return UIMenu(children: [UIMenu(options: .displayInline, children: [open])] + actions.children)
        }
        hearth.dragItems = { entry in
            ChannelActions.dragItems(id: entry.id, login: entry.login, name: entry.name)
        }
        hearth.onIgnite = { [weak self] _ in
            guard let self, self.view.window != nil, !self.hearth.isOutOfSight else { return }
            Haptics.impact(.medium)
        }
    }

    private func open(_ entry: HearthEntry) {
        let channel = entry.stream.map(StreamRouting.channel(from:))
            ?? ChannelInfo(id: entry.id, broadcasterLogin: entry.login, broadcasterName: entry.name, gameID: "", gameName: "", title: "", language: "")
        navigationController?.pushViewController(ChannelViewController(channel: channel), animated: true)
    }

    private func setUpDataSource() {
        let hearthRegistration = UICollectionView.CellRegistration<HearthCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.host(self.hearth)
        }
        let streamRegistration = UICollectionView.CellRegistration<StreamCell, LiveStream> { [weak self] cell, _, stream in
            cell.configure(with: stream, avatarURL: self?.monitor.avatars[stream.userID])
        }
        let cardRegistration = UICollectionView.CellRegistration<StreamCardCell, LiveStream> { [weak self] cell, _, stream in
            cell.configure(with: stream, avatarURL: self?.monitor.avatars[stream.userID])
        }
        let channelRegistration = UICollectionView.CellRegistration<FollowedChannelCell, FavoriteChannel> { [weak self] cell, _, channel in
            cell.alignsWithMargins = self?.usesCards ?? false
            cell.configure(with: Self.listing(for: channel), avatarURL: self?.monitor.avatars[channel.id])
        }
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .hearth:
                return collectionView.dequeueConfiguredReusableCell(using: hearthRegistration, for: indexPath, item: item)
            case .stream(let id, let fresh):
                guard let stream = self?.book[id] else { return nil }
                if fresh || StreamListLayout.usesCards(self?.traitCollection ?? collectionView.traitCollection) {
                    return collectionView.dequeueConfiguredReusableCell(using: cardRegistration, for: indexPath, item: stream)
                }
                return collectionView.dequeueConfiguredReusableCell(using: streamRegistration, for: indexPath, item: stream)
            case .channel(let channel):
                return collectionView.dequeueConfiguredReusableCell(using: channelRegistration, for: indexPath, item: channel)
            }
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<SectionHeaderView>(elementKind: SectionHeaderView.elementKind) { [weak self] view, _, indexPath in
            let section = self?.dataSource.sectionIdentifier(for: indexPath.section)
            view.configure(
                title: Self.title(of: section),
                alignsWithMargins: self?.usesCards ?? false
            )
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
    }

    private static func title(of section: Section?) -> String {
        switch section {
        case .hearth: ""
        case .fresh: String(localized: "Just Went Live")
        case .offline: String(localized: "Channels")
        case .live, .none: String(localized: "Live")
        }
    }

    private func setUpStates() {
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        emptyView.isHidden = true
        view.addSubview(emptyView)
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)
        let emptyCenter = emptyView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
        let loadingCenter = loadingIndicator.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
        emptyCenter.priority = .defaultHigh
        self.emptyCenter = emptyCenter
        self.loadingCenter = loadingCenter
        NSLayoutConstraint.activate([
            emptyView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyCenter,
            emptyView.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            emptyView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingCenter
        ])
    }

    private func render() {
        guard isViewLoaded else { return }
        let live = liveStreams
        let liveIDs = Set(live.map(\.userID))
        let offline = favorites.channels
            .filter { !liveIDs.contains($0.id) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }

        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if hearth.isRunning {
            snapshot.appendSections([.hearth])
            snapshot.appendItems([.hearth], toSection: .hearth)
            showInHearth(live: live)
        }
        let split = StreamListLayout.splitFresh(book.take(live).order.compactMap { book[$0] })
        if !split.fresh.isEmpty {
            snapshot.appendSections([.fresh])
            snapshot.appendItems(split.fresh.map { Item.stream($0.id, fresh: true) }, toSection: .fresh)
        }
        if !split.rest.isEmpty {
            snapshot.appendSections([.live])
            snapshot.appendItems(split.rest.map { Item.stream($0.id, fresh: false) }, toSection: .live)
        }
        if monitor.status == .loaded, !offline.isEmpty {
            snapshot.appendSections([.offline])
            snapshot.appendItems(offline.map(Item.channel), toSection: .offline)
        }
        snapshot.reconfigureItems(snapshot.reconfigurableItems(since: dataSource.snapshot()).filter { $0 != .hearth })
        dataSource.apply(snapshot, animatingDifferences: view.window != nil)
        keyboardFocus?.refresh()

        if monitor.status != .loading { refreshControl.endRefreshing() }
        offerLineup()
        applyState(hasFavorites: !favorites.channels.isEmpty, showsItems: snapshot.numberOfItems > (hearth.isRunning ? 1 : 0))
    }

    /// Share in the bar once there is somebody to share: up to a dozen favorites as one link.
    private func offerLineup() {
        guard !favorites.channels.isEmpty else {
            navigationItem.rightBarButtonItem = nil
            return
        }
        guard navigationItem.rightBarButtonItem == nil else { return }
        let item = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), primaryAction: UIAction(
            image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                guard let self else { return }
                LineupPickerViewController.present(from: self)
            })
        item.accessibilityLabel = String(localized: "Share Lineup", comment: "Title of the page that picks favorite channels to send as one link")
        item.accessibilityIdentifier = "favorites.share"
        navigationItem.rightBarButtonItem = item
    }

    private var liveStreams: [LiveStream] {
        #if DEBUG
        guard !posedLive.isEmpty else { return monitor.liveStreams }
        return (monitor.liveStreams.filter { posedLive[$0.userID] == nil } + posedLive.values).sorted { $0.viewerCount > $1.viewerCount }
        #else
        return monitor.liveStreams
        #endif
    }

    /// Hands the hearth every favorite the monitor has checked: the live ones by audience, then the rest in the order
    /// they were starred, the newest in the middle of the floor. A favorite not checked yet waits, so one starred
    /// while live never shows as a coal that then catches fire.
    private func showInHearth(live: [LiveStream]) {
        guard monitor.status == .loaded else { return }
        let liveIDs = Set(live.map(\.userID))
        let checked = monitor.checkedIDs
        let starred = Dictionary(favorites.channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let burning = live.compactMap { stream -> HearthEntry? in
            guard starred[stream.userID] != nil else { return nil }
            return HearthEntry(id: stream.userID, login: stream.userLogin, name: stream.userName.isEmpty ? stream.userLogin : stream.userName, avatarURL: monitor.avatars[stream.userID], stream: stream)
        }
        let resting = favorites.channels
            .filter { !liveIDs.contains($0.id) && checked.contains($0.id) }
            .map { HearthEntry(id: $0.id, login: $0.login, name: $0.displayName, avatarURL: monitor.avatars[$0.id], stream: nil) }
        hearth.show(burning + resting)
    }

    #if DEBUG
    /// Poses a favorite going live in front of the viewer, for a capture of the moment and a measurement of its frames:
    /// the first coal is handed to the page as a live stream, as the next refresh would.
    func poseIgnitionForScreenshot() {
        let liveIDs = Set(liveStreams.map(\.userID))
        guard let channel = favorites.channels.first(where: { !liveIDs.contains($0.id) }) else { return }
        posedLive[channel.id] = LiveStream(
            id: "posed-" + channel.id,
            userID: channel.id,
            userLogin: channel.login,
            userName: channel.displayName,
            gameID: "509658",
            gameName: "Just Chatting",
            title: "Going live",
            viewerCount: 4_200,
            startedAt: Date(),
            language: "en",
            thumbnailURLTemplate: ""
        )
        render()
    }

    /// Drags a finger through the hearth for `seconds`, for a measurement of its frames while it is stirred.
    func poseStirForScreenshot(seconds: Double) {
        hearth.rehearseStir(seconds: seconds)
    }

    /// Logs what VoiceOver reads in the hearth.
    func logHearthReadingForScreenshot() {
        hearth.logReading()
    }

    /// Pokes favorites in the hearth so they play their sounds.
    func posePlayForScreenshot(count: Int) {
        hearth.rehearsePlay(count: count)
    }

    /// Throws a coal across the hearth.
    func poseThrowForScreenshot() {
        hearth.rehearseThrow()
    }
    #endif

    private func applyState(hasFavorites: Bool, showsItems: Bool) {
        switch monitor.status {
        case .loading where !showsItems && hasFavorites:
            loadingIndicator.startAnimating()
            emptyView.isHidden = true
        case .failed(let message) where !showsItems:
            loadingIndicator.stopAnimating()
            emptyView.setMessage(message)
            emptyView.onRetry = { [weak self] in self?.monitor.refresh(force: true) }
            emptyView.isHidden = false
        default:
            loadingIndicator.stopAnimating()
            emptyView.setMessage(String(localized: "Tap the star on any channel, or press and hold a stream, to keep it here. No account needed."))
            emptyView.onRetry = nil
            emptyView.isHidden = hasFavorites
        }
    }

    @objc private func pullToRefresh() {
        Haptics.selection()
        monitor.refresh(force: true)
    }

    private static func listing(for channel: FavoriteChannel) -> FollowedChannel {
        FollowedChannel(id: channel.id, broadcasterLogin: channel.login, broadcasterName: channel.displayName, followedAt: channel.addedAt)
    }

    private static func channelInfo(for channel: FavoriteChannel) -> ChannelInfo {
        ChannelInfo(id: channel.id, broadcasterLogin: channel.login, broadcasterName: channel.displayName, gameID: "", gameName: "", title: "", language: "")
    }
}

extension FavoritesViewController: UICollectionViewDragDelegate {
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: any UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .stream(let id, _):
            guard let stream = book[id] else { return [] }
            return ChannelActions.dragItems(id: stream.userID, login: stream.userLogin, name: stream.userName)
        case .channel(let channel):
            return ChannelActions.dragItems(id: channel.id, login: channel.login, name: channel.displayName)
        case .hearth, .none:
            return []
        }
    }
}

extension FavoritesViewController: UICollectionViewDelegate {
    private func picture(of item: Item) -> UIImageView? {
        StreamOpening.picture(at: dataSource.indexPath(for: item), in: collectionView)
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) != .hearth
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) != .hearth
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateHearthSight()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        Haptics.selection()
        switch item {
        case .hearth:
            return
        case .stream(let id, _):
            guard let stream = book[id] else { return }
            StreamOpening.open(StreamRouting.channel(from: stream), from: self) { [weak self] in self?.picture(of: item) }
        case .channel(let channel):
            navigationController?.pushViewController(ChannelViewController(channel: Self.channelInfo(for: channel)), animated: true)
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .stream(let id, _):
            guard let stream = book[id] else { return nil }
            return ChannelActions.configuration(login: stream.userLogin, broadcasterID: stream.userID, name: stream.userName, from: self)
        case .channel(let channel):
            return ChannelActions.configuration(login: channel.login, broadcasterID: channel.id, name: channel.displayName, from: self)
        case .hearth, .none:
            return nil
        }
    }
}
