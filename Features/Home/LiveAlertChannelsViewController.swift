import UIKit
import Combine
import EmbrCore
import MidgarCore

/// Every channel the viewer follows with a bell on each, favorites first: live alerts are quiet until a channel is
/// picked here, from any channel's menu or from an alert's swipe. Alerts come from the followed channels only, so a
/// favorite the viewer does not follow is not listed.
@MainActor
final class LiveAlertChannelsViewController: UIViewController {
    private enum Section: Hashable {
        case favorites
        case following
    }

    private struct Item: Hashable {
        let section: Section
        let id: String
        let login: String
        let name: String
    }

    private let api: TwitchAPIProviding
    private let auth: AuthControlling
    private let center: LiveAlertCenter
    private let searchController = UISearchController(searchResultsController: nil)
    private let statusLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var followed: [FollowedChannel] = []
    private var loaded = false
    private var failed = false
    private var signedIn = true
    private var cancellables = Set<AnyCancellable>()

    init(
        api: TwitchAPIProviding = AppContainer.shared.api,
        auth: AuthControlling = AppContainer.shared.auth,
        center: LiveAlertCenter = .shared
    ) {
        self.api = api
        self.auth = auth
        self.center = center
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Choose Channels", comment: "Title of the page that picks which channels send live alerts")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        navigationItem.largeTitleDisplayMode = .never
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = String(localized: "Search channels")
        searchController.searchBar.autocapitalizationType = .none
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        setUpList()
        setUpStatus()
        center.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.apply() }
            .store(in: &cancellables)
        FavoritesStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.apply() }
            .store(in: &cancellables)
        apply()
        load()
    }

    private func setUpList() {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.backgroundColor = Theme.background
        config.headerMode = .supplementary
        config.footerMode = .supplementary
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: StreamListLayout.readableList(using: config))
        collectionView.backgroundColor = Theme.background
        collectionView.keyboardDismissMode = .onDrag
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            self?.configure(cell, with: item)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: row, for: indexPath, item: item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            var content = UIListContentConfiguration.header()
            content.text = self?.dataSource.sectionIdentifier(for: indexPath.section).map(Self.title)
            cell.contentConfiguration = content
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { [weak self] cell, _, indexPath in
            var content = UIListContentConfiguration.footer()
            guard let self else { return }
            let isLast = indexPath.section == dataSource.snapshot().numberOfSections - 1
            content.text = isLast ? footerText() : nil
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            kind == UICollectionView.elementKindSectionHeader
                ? collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
                : collectionView.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
        }
    }

    private func setUpStatus() {
        statusLabel.font = .preferredFont(forTextStyle: .body)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = Theme.secondaryText
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        spinner.hidesWhenStopped = true
        let stack = UIStackView(arrangedSubviews: [spinner, statusLabel])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor, constant: -16),
        ])
    }

    private func configure(_ cell: UICollectionViewListCell, with item: Item) {
        let alerting = center.isAlerting(item.id)
        var content = cell.defaultContentConfiguration()
        content.text = item.name
        content.secondaryText = item.login.caseInsensitiveCompare(item.name) == .orderedSame ? nil : item.login
        content.secondaryTextProperties.color = Theme.secondaryText
        content.image = UIImage(systemName: alerting ? "bell.badge.fill" : "bell.slash")
        content.imageProperties.tintColor = alerting ? Theme.accent : Theme.secondaryText
        cell.contentConfiguration = content
        cell.configurationUpdateHandler = { cell, state in
            cell.backgroundConfiguration = Theme.groupedRowBackground(for: state)
        }
        let toggle = UISwitch()
        toggle.isOn = alerting
        toggle.onTintColor = Theme.accent
        toggle.addAction(UIAction { [weak self] action in
            guard let toggle = action.sender as? UISwitch else { return }
            self?.set(item, toggle.isOn)
        }, for: .valueChanged)
        cell.accessories = [.customView(configuration: .init(customView: toggle, placement: .trailing()))]
        cell.accessibilityLabel = item.name
        cell.accessibilityValue = alerting
            ? String(localized: "Live alerts on", comment: "VoiceOver, a channel's live alerts")
            : String(localized: "Live alerts off", comment: "VoiceOver, a channel's live alerts")
        cell.accessibilityTraits = .button
    }

    private func set(_ item: Item, _ isOn: Bool) {
        center.setAlerting(item.id, isOn)
        Haptics.selection()
    }

    private func load() {
        spinner.startAnimating()
        Task {
            guard let user = await auth.currentUser() else {
                signedIn = false
                loaded = true
                apply()
                return
            }
            var collected: [FollowedChannel] = []
            var cursor: String?
            for _ in 0..<20 {
                guard let page = try? await api.followedChannels(userID: user.id, after: cursor, first: 100) else {
                    failed = collected.isEmpty
                    break
                }
                collected += page.items
                cursor = page.cursor
                if cursor == nil { break }
            }
            followed = collected
            loaded = true
            MidgarLog.info("live alert channels: \(collected.count) followed, \(center.pickedCount) picked", category: .app)
            apply()
        }
    }

    private func apply() {
        let query = searchController.searchBar.text?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        let matches: (String, String) -> Bool = { login, name in
            query.isEmpty || login.lowercased().contains(query) || name.lowercased().contains(query)
        }
        let order: (Item, Item) -> Bool = { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let favoriteIDs = Set(FavoritesStore.shared.channels.map(\.id))
        let items = followed
            .filter { matches($0.broadcasterLogin, $0.broadcasterName) }
            .map { channel in
                Item(
                    section: favoriteIDs.contains(channel.id) ? .favorites : .following,
                    id: channel.id,
                    login: channel.broadcasterLogin,
                    name: channel.broadcasterName.isEmpty ? channel.broadcasterLogin : channel.broadcasterName
                )
            }
            .sorted(by: order)
        let favorites = items.filter { $0.section == .favorites }
        let following = items.filter { $0.section == .following }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !favorites.isEmpty {
            snapshot.appendSections([.favorites])
            snapshot.appendItems(favorites, toSection: .favorites)
        }
        if !following.isEmpty {
            snapshot.appendSections([.following])
            snapshot.appendItems(following, toSection: .following)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: false)
        if loaded { spinner.stopAnimating() }
        statusLabel.text = statusText(isEmpty: snapshot.numberOfItems == 0, searching: !query.isEmpty)
        statusLabel.isHidden = statusLabel.text == nil
    }

    private func statusText(isEmpty: Bool, searching: Bool) -> String? {
        if !signedIn {
            return String(localized: "Sign in with Twitch to pick the channels you follow that send live alerts.", comment: "Choose Channels, signed out")
        }
        guard loaded, isEmpty else { return nil }
        if searching { return String(localized: "No channel you follow matches.", comment: "Choose Channels, search found nothing") }
        if failed { return String(localized: "Couldn’t load the channels you follow. Try again in a moment.", comment: "Choose Channels, loading failed") }
        return String(localized: "Channels you follow on Twitch show up here.", comment: "Choose Channels, follows nothing")
    }

    private func footerText() -> String {
        switch center.mode {
        case .picked:
            String(localized: "Only the channels you turn on here tell you when they go live. Every channel still shows up in Activity.", comment: "Choose Channels footer")
        case .favorites:
            String(localized: "Your favorites and the channels you turn on here tell you when they go live. Every channel still shows up in Activity.", comment: "Choose Channels footer")
        case .everyone:
            String(localized: "Every channel you follow tells you when it goes live unless you turn it off here.", comment: "Choose Channels footer")
        case .off:
            String(localized: "Live alerts are off. Turning on a channel turns them back on for the channels you pick.", comment: "Choose Channels footer")
        }
    }

    private static func title(_ section: Section) -> String {
        switch section {
        case .favorites: String(localized: "Favorites")
        case .following: String(localized: "Following")
        }
    }
}

extension LiveAlertChannelsViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        set(item, !center.isAlerting(item.id))
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, let item = dataSource.itemIdentifier(for: path) else { return nil }
        return ChannelActions.configuration(login: item.login, broadcasterID: item.id, name: item.name, from: self)
    }
}

extension LiveAlertChannelsViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        apply()
    }
}
