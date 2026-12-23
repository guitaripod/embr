import EmbrCore
import SDWebImage
import UIKit

/// The channel's emotes on a rail, each a tap away from the line being written.
final class ShareEmoteRow: UIView {
    private static let side: CGFloat = 46

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var emotes: [String: Emote] = [:]
    private let onPick: (Emote) -> Void

    init(onPick: @escaping (Emote) -> Void) {
        self.onPick = onPick
        super.init(frame: .zero)
        let layout = UICollectionViewCompositionalLayout { _, _ in
            let size = NSCollectionLayoutSize(widthDimension: .absolute(Self.side), heightDimension: .absolute(Self.side))
            let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
            section.orthogonalScrollingBehavior = .continuous
            section.interGroupSpacing = 6
            return section
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.isScrollEnabled = false
        collectionView.clipsToBounds = false
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(collectionView)
        let registration = UICollectionView.CellRegistration<ShareEmoteCell, String> { [weak self] cell, _, name in
            self?.emotes[name].map(cell.show)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, name in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: name)
        }
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: Self.side),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows the emotes, or steps aside for a channel without any.
    func show(_ offered: [Emote]) {
        emotes = Dictionary(offered.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        var seen = Set<String>()
        snapshot.appendItems(offered.map(\.name).filter { seen.insert($0).inserted })
        dataSource.apply(snapshot, animatingDifferences: false)
        isHidden = offered.isEmpty
    }
}

extension ShareEmoteRow: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let name = dataSource.itemIdentifier(for: indexPath), let emote = emotes[name] else { return }
        onPick(emote)
    }
}

private final class ShareEmoteCell: UICollectionViewCell {
    private let picture = SDAnimatedImageView()
    private var loadTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = Theme.groupedRow
        contentView.layer.cornerRadius = 12
        contentView.layer.cornerCurve = .continuous
        picture.contentMode = .scaleAspectFit
        picture.autoPlayAnimatedImage = SettingsStore.shared.current.animateEmotes && !Motion.reduced
        picture.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(picture)
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
            picture.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -7),
            picture.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 5),
            picture.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -5),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.5 : 1 }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        picture.image = nil
    }

    func show(_ emote: Emote) {
        accessibilityLabel = emote.name
        loadTask = Task { [weak self] in
            let image = await AppContainer.shared.images.emoteImage(for: emote, scale: .x2)
            guard !Task.isCancelled else { return }
            self?.picture.image = image
        }
    }
}
