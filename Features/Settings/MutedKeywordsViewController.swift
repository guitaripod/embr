import UIKit

@MainActor
final class MutedKeywordsViewController: UIViewController {
    private let store: SettingsStore
    private var keywords: [String]
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let emptyLabel = UILabel()

    init(store: SettingsStore = .shared) {
        self.store = store
        self.keywords = store.current.mutedKeywordList
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Muted Keywords")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.groupedBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .add,
            primaryAction: UIAction { [weak self] _ in self?.presentAddKeyword() }
        )
        keepTitleWhole()
        setUpCollectionView()
        setUpEmptyLabel()
        setUpDataSource()
        applySnapshot()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let latest = store.current.mutedKeywordList
        guard latest != keywords else { return }
        keywords = latest
        applySnapshot()
    }

    private func setUpCollectionView() {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.backgroundColor = Theme.groupedBackground
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, let keyword = self.dataSource.itemIdentifier(for: indexPath) else { return nil }
            let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, _, completion in
                self?.remove(keyword)
                completion(true)
            }
            return UISwipeActionsConfiguration(actions: [delete])
        }
        let layout = StreamListLayout.readableList(using: config)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = Theme.groupedBackground
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func setUpEmptyLabel() {
        emptyLabel.text = String(localized: "No muted keywords.\nTap + to hide any chat message containing a word or phrase.")
        emptyLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15))
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32)
        ])
    }

    private func setUpDataSource() {
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, _, keyword in
            var content = cell.defaultContentConfiguration()
            content.text = keyword
            content.image = UIImage(systemName: "character.bubble")
            cell.contentConfiguration = content
            cell.backgroundConfiguration = Theme.groupedRowBackground()
        }
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { collectionView, indexPath, keyword in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: keyword)
        }
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(keywords, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: true)
        emptyLabel.isHidden = !keywords.isEmpty
    }

    private func presentAddKeyword() {
        let alert = UIAlertController(
            title: String(localized: "Mute a Keyword"),
            message: String(localized: "Messages containing this word or phrase will be hidden from chat."),
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = String(localized: "Word or phrase")
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Add"), style: .default) { [weak self, weak alert] _ in
            guard let self, let text = alert?.textFields?.first?.text else { return }
            self.add(text)
        })
        present(alert, animated: true)
    }

    private func add(_ raw: String) {
        let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        guard !keywords.contains(where: { $0.caseInsensitiveCompare(keyword) == .orderedSame }) else {
            Haptics.notify(.warning)
            return
        }
        keywords.append(keyword)
        keywords.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        Haptics.selection()
        persist()
        applySnapshot()
    }

    private func remove(_ keyword: String) {
        keywords.removeAll { $0 == keyword }
        Haptics.selection()
        persist()
        applySnapshot()
    }

    private func persist() {
        store.update { $0.mutedKeywords = keywords }
    }
}
