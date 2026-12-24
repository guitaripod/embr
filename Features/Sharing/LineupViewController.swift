import Combine
import EmbrCore
import MidgarCore
import UIKit

/// The channels a friend picked, the live ones on top, each a tap from its stream and all of them a tap from Favorites.
@MainActor
final class LineupViewController: UIViewController {
    private enum Item: Hashable {
        case stream(String)
        case channel(String)
    }

    private enum Section: Hashable { case live, offline }

    private let logins: [String]
    private let api: TwitchAPIProviding
    private let favorites: FavoritesStore
    private var people: [TwitchUser] = []
    private var streams: [String: LiveStream] = [:]
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let addButton = UIButton(configuration: .filled())
    private let spinner = UIActivityIndicatorView(style: .large)
    private let emptyView = EmptyStateView(
        symbol: "person.2.slash",
        message: String(localized: "Nobody in this lineup could be found on Twitch right now.", comment: "Empty state of a list of channels a friend sent"))
    private var loadTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(logins: [String], api: TwitchAPIProviding = AppContainer.shared.api, favorites: FavoritesStore = .shared) {
        self.logins = logins
        self.api = api
        self.favorites = favorites
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Lineup", comment: "A list of channels a friend sent")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { loadTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setUpList()
        setUpAddButton()
        setUpStates()
        let share = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), primaryAction: nil)
        share.accessibilityLabel = String(localized: "Share", comment: "Clip feed button")
        share.primaryAction = UIAction(image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak share] _ in
            guard let self else { return }
            ShareSheet.present(SharePage(link: .lineup(self.logins), title: self.title ?? ""), from: self, anchor: share)
        }
        navigationItem.rightBarButtonItem = share
        placeTitle()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (page: LineupViewController, _) in
            page.placeTitle()
        }
        favorites.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.updateAddButton() } }
            .store(in: &cancellables)
        load()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("lineup", feature: true)
    }

    /// In the largest letters the name is wider than the page in some languages and the rows want the room, so it stands in
    /// the bar, where it shrinks to fit.
    private func placeTitle() {
        let isInBar = traitCollection.stacksRows
        navigationItem.largeTitleDisplayMode = isInBar ? .never : .always
        if isInBar { fitTitle() } else { navigationItem.titleView = nil }
    }

    /// The last channel can be scrolled clear of the button, which takes two lines in long languages and large letters.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let room = addButton.isHidden ? 0 : addButton.bounds.height + 34
        if collectionView.contentInset.bottom != room { collectionView.contentInset.bottom = room }
    }

    private func load() {
        spinner.startAnimating()
        emptyView.isHidden = true
        loadTask = Task { [weak self, api, logins] in
            let found = await Self.people(named: logins, api: api)
            let live = await (try? api.streams(userIDs: found.map(\.id))) ?? []
            guard let self, !Task.isCancelled else { return }
            self.people = found
            self.streams = Dictionary(live.map { ($0.userID, $0) }, uniquingKeysWith: { first, _ in first })
            self.spinner.stopAnimating()
            self.render()
        }
    }

    /// Everyone in the lineup in the order they were put, without a name Twitch no longer knows.
    private static func people(named logins: [String], api: TwitchAPIProviding) async -> [TwitchUser] {
        await withTaskGroup(of: (Int, TwitchUser?).self) { group in
            for (index, login) in logins.enumerated() {
                group.addTask { (index, try? await api.user(login: login)) }
            }
            var found: [(Int, TwitchUser)] = []
            for await (index, user) in group {
                if let user { found.append((index, user)) }
            }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private func render() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let live = people.filter { streams[$0.id] != nil }.sorted { (streams[$0.id]?.viewerCount ?? 0) > (streams[$1.id]?.viewerCount ?? 0) }
        let offline = people.filter { streams[$0.id] == nil }
        if !live.isEmpty {
            snapshot.appendSections([.live])
            snapshot.appendItems(live.map { .stream($0.id) })
        }
        if !offline.isEmpty {
            snapshot.appendSections([.offline])
            snapshot.appendItems(offline.map { .channel($0.id) })
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        emptyView.isHidden = !people.isEmpty
        updateAddButton()
    }

    private var missing: [TwitchUser] { people.filter { !favorites.isFavorite($0.id) } }

    private func updateAddButton() {
        let done = missing.isEmpty
        addButton.isHidden = people.isEmpty
        addButton.isEnabled = !done
        addButton.configuration?.title = done
            ? String(localized: "All in Favorites", comment: "Button once every channel of a lineup is a favorite")
            : String(localized: "Add All to Favorites", comment: "Button that keeps every channel of a lineup")
        addButton.configuration?.image = UIImage(systemName: done ? "checkmark" : "star.fill")
        view.setNeedsLayout()
    }

    /// Keeps the order the friend put them in: the first of the lineup ends up on top of Favorites.
    private func addAll() {
        let now = Date()
        for (index, person) in missing.enumerated() {
            favorites.add(id: person.id, login: person.login, name: person.displayName, addedAt: now.addingTimeInterval(-Double(index) / 100))
        }
        Haptics.notify(.success)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "All in Favorites", comment: "Button once every channel of a lineup is a favorite"))
    }

    private func person(_ id: String) -> TwitchUser? { people.first { $0.id == id } }

    private func setUpList() {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            MainActor.assumeIsolated {
                let isLive = self?.dataSource?.sectionIdentifier(for: index) == .live
                let section = isLive
                    ? StreamListLayout.streamsSection(environment: environment)
                    : StreamListLayout.channelRowsSection(environment: environment, estimatedHeight: 56)
                section.contentInsets.top = 6
                section.contentInsets.bottom = 16
                let header = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1), heightDimension: .absolute(StreamListLayout.headerHeight(environment.traitCollection))),
                    elementKind: SectionHeaderView.elementKind, alignment: .top)
                StreamListLayout.attachHeader(header, to: section)
                return section
            }
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.preservesSuperviewLayoutMargins = true
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        setUpCells()
    }

    private func setUpCells() {
        let rows = UICollectionView.CellRegistration<StreamCell, LiveStream> { [weak self] cell, _, stream in
            cell.configure(with: stream, avatarURL: self?.person(stream.userID)?.profileImageURL)
        }
        let cards = UICollectionView.CellRegistration<StreamCardCell, LiveStream> { [weak self] cell, _, stream in
            cell.configure(with: stream, avatarURL: self?.person(stream.userID)?.profileImageURL)
        }
        let channels = UICollectionView.CellRegistration<FollowedChannelCell, TwitchUser> { [weak self] cell, _, person in
            cell.alignsWithMargins = self.map { StreamListLayout.usesCards($0.traitCollection) } ?? false
            let listing = FollowedChannel(id: person.id, broadcasterLogin: person.login, broadcasterName: person.displayName, followedAt: Date())
            cell.configure(with: listing, avatarURL: person.profileImageURL)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .stream(let id):
                guard let stream = self?.streams[id] else { return nil }
                return StreamListLayout.usesCards(collectionView.traitCollection)
                    ? collectionView.dequeueConfiguredReusableCell(using: cards, for: indexPath, item: stream)
                    : collectionView.dequeueConfiguredReusableCell(using: rows, for: indexPath, item: stream)
            case .channel(let id):
                guard let person = self?.person(id) else { return nil }
                return collectionView.dequeueConfiguredReusableCell(using: channels, for: indexPath, item: person)
            }
        }
        let headers = UICollectionView.SupplementaryRegistration<SectionHeaderView>(elementKind: SectionHeaderView.elementKind) { [weak self] view, _, indexPath in
            let isLive = self?.dataSource.sectionIdentifier(for: indexPath.section) == .live
            view.configure(
                title: isLive ? String(localized: "Live") : String(localized: "Channels"),
                alignsWithMargins: self.map { StreamListLayout.usesCards($0.traitCollection) } ?? false)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headers, for: indexPath)
        }
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: LineupViewController, _: UITraitCollection) in
            var snapshot = controller.dataSource.snapshot()
            snapshot.reloadSections(snapshot.sectionIdentifiers)
            controller.dataSource.apply(snapshot, animatingDifferences: false)
            controller.collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    private func setUpAddButton() {
        addButton.configuration?.imagePadding = 8
        addButton.configuration?.cornerStyle = .capsule
        addButton.configuration?.buttonSize = .large
        addButton.configuration?.baseBackgroundColor = Theme.accent
        addButton.configuration?.baseForegroundColor = Theme.onAccent
        addButton.isHidden = true
        addButton.addAction(UIAction { [weak self] _ in self?.addAll() }, for: .primaryActionTriggered)
        addButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(addButton)
        let wide = addButton.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -32)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            wide,
            addButton.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            addButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            addButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
        ])
    }

    private func setUpStates() {
        spinner.hidesWhenStopped = true
        spinner.color = Theme.secondaryText
        emptyView.isHidden = true
        emptyView.onRetry = { [weak self] in self?.load() }
        for state in [spinner, emptyView] as [UIView] {
            state.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(state)
            NSLayoutConstraint.activate([
                state.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                state.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
                state.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            ])
        }
    }
}

extension LineupViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        Haptics.selection()
        switch item {
        case .stream(let id):
            guard let stream = streams[id] else { return }
            StreamOpening.open(StreamRouting.channel(from: stream), from: self) { [weak self] in
                guard let self else { return nil }
                return StreamOpening.picture(at: self.dataSource.indexPath(for: item), in: self.collectionView)
            }
        case .channel(let id):
            guard let person = person(id) else { return }
            let channel = ChannelInfo(
                id: person.id, broadcasterLogin: person.login, broadcasterName: person.displayName, gameID: "", gameName: "", title: "", language: "")
            navigationController?.pushViewController(ChannelViewController(channel: channel), animated: true)
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .stream(let id), .channel(let id):
            guard let person = person(id) else { return nil }
            return ChannelActions.configuration(login: person.login, broadcasterID: person.id, name: person.displayName, from: self)
        case nil:
            return nil
        }
    }
}
