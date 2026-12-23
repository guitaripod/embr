import EmbrCore
import MidgarCore
import UIKit

/// Picks up to a dozen favorites to send as a lineup: the live ones first and already chosen, a name to send them under, and
/// one link that burns with whoever is live when a friend opens it.
@MainActor
final class LineupPickerViewController: UIViewController {
    private enum Row: Hashable {
        case name
        case channel(String)
    }

    private let channels: [FavoriteChannel]
    private let live: Set<String>
    private let avatars: [String: URL]
    private let images: ImageLoading
    private var picked: [String]
    private var pictures: [String: UIImage] = [:]
    private var sender = UserDefaults.standard.string(forKey: ShareComposerViewController.nameKey) ?? ""
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Row>!
    private var loadTask: Task<Void, Never>?

    private static let avatarSide: CGFloat = 36

    init(favorites: FavoritesStore = .shared, monitor: FavoritesLiveMonitor = .shared, images: ImageLoading = AppContainer.shared.images) {
        let live = Set(monitor.liveStreams.map(\.userID))
        let burning = favorites.channels.filter { live.contains($0.id) }
        self.live = live
        channels = burning + favorites.channels.filter { !live.contains($0.id) }
        avatars = monitor.avatars
        picked = channels.prefix(SharedLink.lineupLimit).map(\.id)
        self.images = images
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Share Lineup", comment: "Title of the page that picks favorite channels to send as one link")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { loadTask?.cancel() }

    static func present(from host: UIViewController) {
        let navigation = UINavigationController(rootViewController: LineupPickerViewController())
        ChatCardSheet.configure(navigation, detents: [.large()])
        host.present(navigation, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.groupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let share = UIBarButtonItem(title: String(localized: "Share", comment: "Clip feed button"), primaryAction: UIAction(
            title: String(localized: "Share", comment: "Clip feed button")) { [weak self] _ in self?.share() })
        share.style = .done
        share.accessibilityIdentifier = "lineup.share"
        navigationItem.rightBarButtonItem = share
        keepTitleWhole()
        setUpList()
        apply()
        loadTask = Task { [weak self] in await self?.loadPictures() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("share_lineup", feature: true)
    }

    private func share() {
        let logins = channels.filter { picked.contains($0.id) }.map(\.login)
        guard let link = SharedLink.lineup(of: logins) else { return }
        view.endEditing(true)
        let name = SharedLine.name(sender)
        UserDefaults.standard.set(name, forKey: ShareComposerViewController.nameKey)
        let names = channels.filter { picked.contains($0.id) }.map(\.displayName)
        ShareSheet.present(
            SharePage(link: link, title: names.formatted(.list(type: .and))), sender: name, from: self, anchor: navigationItem.rightBarButtonItem)
    }

    private func toggle(_ id: String) {
        if let index = picked.firstIndex(of: id) {
            picked.remove(at: index)
        } else if picked.count < SharedLink.lineupLimit {
            picked.append(id)
        } else {
            Haptics.notify(.warning)
            return
        }
        Haptics.selection()
        navigationItem.rightBarButtonItem?.isEnabled = !picked.isEmpty
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(channels.map { .channel($0.id) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func apply() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Row>()
        snapshot.appendSections([0, 1])
        snapshot.appendItems([.name], toSection: 0)
        snapshot.appendItems(channels.map { .channel($0.id) }, toSection: 1)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func loadPictures() async {
        let scale = traitCollection.displayScale
        for channel in channels {
            guard let url = avatars[channel.id], let picture = await images.avatarImage(for: url, side: Self.avatarSide, scale: scale), !Task.isCancelled else { continue }
            pictures[channel.id] = picture
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems([.channel(channel.id)])
            await dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    private func setUpList() {
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.backgroundColor = .clear
        configuration.footerMode = .supplementary
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: StreamListLayout.readableList(using: configuration))
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .onDrag
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        let rows = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            self?.configure(cell, for: id)
        }
        let names = UICollectionView.CellRegistration<LineupNameCell, Row> { [weak self] cell, _, _ in
            cell.configurationUpdateHandler = { cell, _ in cell.backgroundConfiguration = Theme.groupedRowBackground() }
            cell.show(self?.sender ?? "") { self?.sender = $0 }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, row in
            switch row {
            case .name: collectionView.dequeueConfiguredReusableCell(using: names, for: indexPath, item: row)
            case .channel(let id): collectionView.dequeueConfiguredReusableCell(using: rows, for: indexPath, item: id)
            }
        }
        let footers = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { view, _, indexPath in
            var content = UIListContentConfiguration.groupedFooter()
            content.text = indexPath.section == 0
                ? String(localized: "Whoever is live when a friend opens the link is on top, burning.", comment: "Under the name a lineup of channels is sent with")
                : String(localized: "A lineup holds up to \(SharedLink.lineupLimit) channels.", comment: "Under the channels to pick for a lineup")
            view.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: footers, for: indexPath)
        }
    }

    private func configure(_ cell: UICollectionViewListCell, for id: String) {
        guard let channel = channels.first(where: { $0.id == id }) else { return }
        let isPicked = picked.contains(id)
        var content = cell.defaultContentConfiguration()
        content.text = channel.displayName
        content.image = pictures[id] ?? UIImage(systemName: "person.crop.circle.fill")
        content.imageProperties.tintColor = Theme.secondaryText
        content.imageProperties.maximumSize = CGSize(width: Self.avatarSide, height: Self.avatarSide)
        content.imageProperties.reservedLayoutSize = CGSize(width: Self.avatarSide, height: Self.avatarSide)
        content.imageProperties.cornerRadius = Self.avatarSide / 2
        if live.contains(id) {
            content.secondaryText = String(localized: "LIVE")
            content.prefersSideBySideTextAndSecondaryText = true
            content.secondaryTextProperties.color = Theme.liveDot
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1).withWeight(.heavy)
        }
        cell.contentConfiguration = content
        cell.configurationUpdateHandler = { cell, state in cell.backgroundConfiguration = Theme.groupedRowBackground(for: state) }
        let mark = UIImageView(image: UIImage(systemName: isPicked ? "checkmark.circle.fill" : "circle"))
        mark.tintColor = isPicked ? Theme.accent : .tertiaryLabel
        mark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 21, weight: .semibold)
        cell.accessories = [.customView(configuration: .init(customView: mark, placement: .trailing()))]
        cell.accessibilityTraits = isPicked ? [.button, .selected] : .button
    }
}

extension LineupPickerViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool { indexPath.section == 1 }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if case .channel(let id) = dataSource.itemIdentifier(for: indexPath) { toggle(id) }
    }
}

/// The optional name a lineup is sent under.
private final class LineupNameCell: UICollectionViewListCell {
    private let field = UITextField()
    private var onChange: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        field.placeholder = String(localized: "Your name, if you like", comment: "Placeholder of the optional name a line of chat is signed with")
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.autocorrectionType = .no
        field.textContentType = .nickname
        field.returnKeyType = .done
        field.clearButtonMode = .whileEditing
        field.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(field)
        field.addAction(UIAction { [weak self] _ in self.map { $0.onChange?($0.field.text ?? "") } }, for: .editingChanged)
        field.addAction(UIAction { [weak self] _ in self?.field.resignFirstResponder() }, for: .editingDidEndOnExit)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: contentView.topAnchor),
            field.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            field.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            field.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 50),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ name: String, onChange: @escaping (String) -> Void) {
        if !field.isFirstResponder { field.text = name }
        self.onChange = onChange
    }
}
