import UIKit

/// One tile of a sideways rail: a picture, a title and a line under it.
@MainActor
final class RailTile: UIControl {
    struct Content {
        let title: String
        let subtitle: String?
        let imageURL: URL?
        let badge: String?
        let symbol: String?

        init(title: String, subtitle: String? = nil, imageURL: URL?, badge: String? = nil, symbol: String? = nil) {
            self.title = title
            self.subtitle = subtitle
            self.imageURL = imageURL
            self.badge = badge
            self.symbol = symbol
        }
    }

    private let image = UIImageView()
    private var loadTask: Task<Void, Never>?
    var onTap: (() -> Void)?

    init(_ content: Content, width: CGFloat, aspect: CGFloat, round: Bool = false, images: ImageLoading = AppContainer.shared.images) {
        super.init(frame: .zero)
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.backgroundColor = Theme.surface
        image.layer.cornerRadius = round ? width / 2 : 10
        image.layer.cornerCurve = .continuous
        image.isUserInteractionEnabled = false
        image.accessibilityIgnoresInvertColors = true

        let title = DetailStyle.label(.subheadline, size: 14, weight: .semibold, lines: 2)
        title.text = content.title
        title.textAlignment = round ? .center : .natural
        let subtitle = DetailStyle.label(.caption1, size: 12, weight: .regular, color: Theme.secondaryText)
        subtitle.text = content.subtitle
        subtitle.isHidden = content.subtitle == nil
        subtitle.textAlignment = round ? .center : .natural

        let stack = UIStackView(arrangedSubviews: [image, title, subtitle])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(8, after: image)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        if let badgeText = content.badge {
            let badge = DetailBadge(text: badgeText, symbol: content.symbol, color: .systemRed, filled: true)
            badge.translatesAutoresizingMaskIntoConstraints = false
            image.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.leadingAnchor.constraint(equalTo: image.leadingAnchor, constant: 6),
                badge.bottomAnchor.constraint(equalTo: image.bottomAnchor, constant: -6),
            ])
        } else if let symbol = content.symbol {
            let play = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .bold)))
            play.tintColor = .white
            play.layer.shadowOpacity = 0.4
            play.layer.shadowRadius = 6
            play.layer.shadowOffset = .zero
            play.translatesAutoresizingMaskIntoConstraints = false
            image.addSubview(play)
            NSLayoutConstraint.activate([
                play.centerXAnchor.constraint(equalTo: image.centerXAnchor),
                play.centerYAnchor.constraint(equalTo: image.centerYAnchor),
            ])
        }

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: width),
            image.heightAnchor.constraint(equalTo: image.widthAnchor, multiplier: 1 / aspect),
        ])
        addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onTap?()
        }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = [content.badge, content.title, content.subtitle].compactMap { $0 }.joined(separator: ", ")

        if let url = content.imageURL, let cached = images.cachedImage(for: url) {
            image.image = cached
        } else if let url = content.imageURL {
            let scale = UITraitCollection.current.displayScale
            loadTask = Task { [weak self] in
                let loaded = await images.image(for: url, targetScale: scale)
                guard let self, !Task.isCancelled, let loaded else { return }
                UIView.transition(with: self.image, duration: 0.2, options: .transitionCrossDissolve) { self.image.image = loaded }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { loadTask?.cancel() }

    /// The room tiles with these titles take: two lines of title only when one of them needs both.
    static func size(width: CGFloat, aspect: CGFloat, titles: [String], subtitle: Bool = false) -> CGSize {
        let font = DetailStyle.font(.subheadline, size: 14, weight: .semibold)
        var size = size(width: width, aspect: aspect, subtitle: subtitle)
        if titles.allSatisfy({ ceil(($0 as NSString).size(withAttributes: [.font: font]).width) <= width }) {
            size.height -= floor(font.lineHeight)
        }
        return size
    }

    /// The room a tile takes at most: its picture, two lines of title when it has one and a line of subtitle.
    static func size(width: CGFloat, aspect: CGFloat, title: Bool = true, subtitle: Bool = false) -> CGSize {
        var height = width / aspect
        if title { height += 8 + DetailStyle.font(.subheadline, size: 14, weight: .semibold).lineHeight * 2 }
        if subtitle { height += 6 + DetailStyle.font(.caption1, size: 12, weight: .regular).lineHeight }
        return CGSize(width: width, height: ceil(height) + 2)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15) { self.alpha = self.isHighlighted ? 0.6 : 1 }
        }
    }
}

/// Tiles in a row that scrolls sideways, running to the screen's edges while starting in line with the page.
@MainActor
final class RailView: UIView, UICollectionViewDataSource {
    private let count: Int
    private let size: () -> CGSize
    private let make: (Int) -> UIView
    private var tiles: [Int: UIView] = [:]
    private let layout = UICollectionViewFlowLayout()
    private let collection: UICollectionView
    private var height: NSLayoutConstraint?

    /// A rail of `items`, each tile built by `tile` only when it first scrolls into view, so a rail of a dozen
    /// pictures costs the main thread the few on screen. `size` is a tile's size, read again when the text size changes.
    init<Item>(_ items: [Item], size: @escaping () -> CGSize, spacing: CGFloat = 12, tile: @escaping (Int, Item) -> UIView) {
        count = items.count
        self.size = size
        make = { tile($0, items[$0]) }
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = spacing
        layout.itemSize = size()
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        collection.clipsToBounds = false
        collection.contentInset = UIEdgeInsets(top: 0, left: DetailStyle.gutter, bottom: 0, right: DetailStyle.gutter)
        collection.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "tile")
        collection.dataSource = self
        collection.translatesAutoresizingMaskIntoConstraints = false
        addSubview(collection)
        let height = heightAnchor.constraint(equalToConstant: layout.itemSize.height)
        self.height = height
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: topAnchor),
            collection.bottomAnchor.constraint(equalTo: bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -DetailStyle.gutter),
            collection.trailingAnchor.constraint(equalTo: trailingAnchor, constant: DetailStyle.gutter),
            height,
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.resize()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func resize() {
        let next = size()
        guard next != layout.itemSize else { return }
        layout.itemSize = next
        height?.constant = next.height
        layout.invalidateLayout()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "tile", for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        let tile = tiles[indexPath.item] ?? make(indexPath.item)
        tiles[indexPath.item] = tile
        tile.removeFromSuperview()
        tile.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(tile)
        NSLayoutConstraint.activate([
            tile.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            tile.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
        ])
        return cell
    }
}
