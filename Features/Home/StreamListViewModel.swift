import UIKit
import Combine
import EmbrCore
import MidgarCore

enum StreamRouting {
    static func channel(from stream: LiveStream) -> ChannelInfo {
        ChannelInfo(
            id: stream.userID,
            broadcasterLogin: stream.userLogin,
            broadcasterName: stream.userName,
            gameID: stream.gameID,
            gameName: stream.gameName,
            title: stream.title,
            language: stream.language,
            tags: stream.tags
        )
    }

    static func channel(from channel: WatchedChannel) -> ChannelInfo {
        ChannelInfo(
            id: channel.id,
            broadcasterLogin: channel.login,
            broadcasterName: channel.name,
            gameID: "",
            gameName: "",
            title: "",
            language: ""
        )
    }
}

/// The fold across a grid, with the margins its columns keep to, when the device is open like a book.
struct FoldGrid: Equatable {
    let minX: CGFloat
    let maxX: CGFloat
    let leading: CGFloat
    let trailing: CGFloat
}

@MainActor
enum StreamListLayout {
    private static let cardMinimumWidth: CGFloat = 280
    private static let foldableCardMinimumWidth: CGFloat = 220
    private static let minimumDividedColumn: CGFloat = 120
    private static let cardSpacing: CGFloat = 20
    private static let regularMargin: CGFloat = 20

    /// Windows of regular width show streams as a grid of cards; compact widths (the phone, the
    /// outer display of a foldable, Slide Over, a narrow split) keep the thumbnail-beside-text
    /// rows. A phone turned on its side is regular wide but compact tall, and keeps the rows.
    static func usesCards(_ traits: UITraitCollection) -> Bool {
        traits.horizontalSizeClass == .regular && traits.verticalSizeClass != .compact
    }

    /// The vertical fold across `collectionView`, if the device is open like a book, so a grid can
    /// put half its columns on each page and leave the crease clear. Read when the layout is
    /// built, since the system reports regions only after the first pass.
    static func foldGrid(in collectionView: UICollectionView?) -> FoldGrid? {
        guard let collectionView, case .vertical(let minX, let maxX)? = Fold.region(in: collectionView) else { return nil }
        let margins = collectionView.layoutMargins
        return FoldGrid(
            minX: minX, maxX: maxX, leading: margins.left, trailing: collectionView.bounds.width - margins.right)
    }

    static func make() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { _, environment in
            MainActor.assumeIsolated {
                streamsSection(environment: environment)
            }
        }
    }

    static func streamsSection(environment: NSCollectionLayoutEnvironment, fold: FoldGrid? = nil) -> NSCollectionLayoutSection {
        if usesCards(environment.traitCollection) {
            return cardSection(environment: environment, fold: fold)
        }
        let sideways = OrientationCoordinator.isSideways(environment.traitCollection)
        let width = environment.container.effectiveContentSize.width
        let columns = sideways ? Self.sidewaysColumns(width: width) : (width > 700 ? 2 : 1)
        let height = Self.rowHeight(sideways: sideways)
        let gutter: CGFloat = sideways ? 8 : 14
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
            heightDimension: .estimated(height)
        ))
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: gutter, bottom: 0, trailing: gutter)
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(height)),
            repeatingSubitem: item,
            count: columns
        )
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = sideways ? 6 : 14
        section.contentInsets = NSDirectionalEdgeInsets(top: sideways ? 4 : 10, leading: 0, bottom: sideways ? 4 : 10, trailing: 0)
        return section
    }

    /// A sideways window keeps three rows of streams in view by shortening each one and spending its
    /// width on columns: a third at 980 points and up, a half above 620, one below that.
    static func sidewaysColumns(width: CGFloat) -> Int {
        width >= 980 ? 3 : width >= 620 ? 2 : 1
    }

    static let portraitRowHeight: CGFloat = 96
    static let sidewaysRowHeight: CGFloat = 80

    static func rowHeight(sideways: Bool) -> CGFloat {
        sideways ? sidewaysRowHeight : portraitRowHeight
    }

    static let portraitHeaderHeight: CGFloat = 34
    static let sidewaysHeaderHeight: CGFloat = 24

    static func headerHeight(_ traits: UITraitCollection) -> CGFloat {
        OrientationCoordinator.isSideways(traits) ? sidewaysHeaderHeight : portraitHeaderHeight
    }

    /// How long a stream counts as just started, for the rails that lead with them.
    static let freshWindow: TimeInterval = 60 * 60

    /// The streams that started within `freshWindow`, newest first, and the rest as they came.
    static func splitFresh(_ streams: [LiveStream], now: Date = Date()) -> (fresh: [LiveStream], rest: [LiveStream]) {
        let fresh = streams
            .filter { now.timeIntervalSince($0.startedAt) < freshWindow }
            .sorted { $0.startedAt > $1.startedAt }
        let freshIDs = Set(fresh.map(\.id))
        return (fresh, streams.filter { !freshIDs.contains($0.id) })
    }

    /// Large stream cards on a rail that pages sideways, the next card peeking in: most of a phone's width, at most
    /// 420 points on a wider window, lined up with the rows below it on a phone (each card carries the rows' gutter, so
    /// the header sits where theirs does) and with the card grid on the margins of a wider window.
    static func spotlightRail(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let cards = usesCards(environment.traitCollection)
        let gutter: CGFloat = cards ? 0 : 14
        let available = environment.container.effectiveContentSize.width - 40
        let cardWidth = min(420, max(240, (available * 0.86).rounded()))
        let height = (cardWidth * 9 / 16).rounded() + 96
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(height)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: gutter, bottom: 0, trailing: 0)
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardWidth + gutter), heightDimension: .estimated(height)),
            subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = cards ? 14 : 0
        section.orthogonalScrollingBehavior = .groupPaging
        section.contentInsetsReference = cards ? .layoutMargins : .safeArea
        section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 22, trailing: gutter)
        return section
    }

    /// Cards at least 220 points wide on a phone-sized window and 280 on a wider one, as many to a
    /// row as the window fits, aligned with the large title on the layout margins.
    static func cardSection(environment: NSCollectionLayoutEnvironment, fold: FoldGrid? = nil) -> NSCollectionLayoutSection {
        let minimumWidth = environment.container.effectiveContentSize.width < 1000 ? foldableCardMinimumWidth : cardMinimumWidth
        let columns = max(2, columnCount(environment: environment, minimumWidth: minimumWidth, spacing: cardSpacing))
        let section = grid(columns: columns, spacing: cardSpacing, estimatedHeight: 300, fold: fold)
        section.interGroupSpacing = 26
        section.contentInsets.top = 8
        section.contentInsets.bottom = 28
        return section
    }

    /// Equal columns with `spacing` between them, aligned to the layout margins. Fractional
    /// items have no gutter of their own, so each gives up half the spacing on either side and
    /// the section pulls its outer edges back out to the margins.
    private static func grid(columns: Int, spacing: CGFloat, estimatedHeight: CGFloat, fold: FoldGrid? = nil) -> NSCollectionLayoutSection {
        let columns = fold != nil && columns > 1 && columns % 2 == 1 ? columns + 1 : columns
        if let fold, let divided = dividedGrid(columns: columns, spacing: spacing, estimatedHeight: estimatedHeight, fold: fold) {
            return divided
        }
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
            heightDimension: .estimated(estimatedHeight)
        ))
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: spacing / 2, bottom: 0, trailing: spacing / 2)
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(estimatedHeight)),
            repeatingSubitem: item,
            count: columns
        )
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsetsReference = .layoutMargins
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: -spacing / 2, bottom: 0, trailing: -spacing / 2)
        return section
    }

    /// A grid with half its columns on each side of the fold: the left page's columns end where the
    /// fold begins and the right page's start where it ends. Items are sized in points from the
    /// pages' widths and keep their height estimate. The section sits on the layout margins like
    /// the plain grid, pulled out by half the spacing, so headers line up the same way. When the
    /// pages are too narrow for the columns, two fewer are tried; nil when none fit.
    private static func dividedGrid(columns: Int, spacing: CGFloat, estimatedHeight: CGFloat, fold: FoldGrid) -> NSCollectionLayoutSection? {
        var count = columns
        while count >= 2 {
            if count % 2 == 0, let section = dividedGrid(exactly: count, spacing: spacing, estimatedHeight: estimatedHeight, fold: fold) {
                return section
            }
            count -= 1
        }
        return nil
    }

    private static func dividedGrid(exactly columns: Int, spacing: CGFloat, estimatedHeight: CGFloat, fold: FoldGrid) -> NSCollectionLayoutSection? {
        let perPage = columns / 2
        let gaps = CGFloat(perPage - 1) * spacing
        let leftWidth = (fold.minX - fold.leading - gaps) / CGFloat(perPage)
        let rightWidth = (fold.trailing - fold.maxX - gaps) / CGFloat(perPage)
        guard leftWidth >= minimumDividedColumn, rightWidth >= minimumDividedColumn else { return nil }
        var subitems: [NSCollectionLayoutItem] = []
        for column in 0..<columns {
            let width = column < perPage ? leftWidth : rightWidth
            let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                widthDimension: .absolute(width), heightDimension: .estimated(estimatedHeight)))
            let leading: CGFloat
            switch column {
            case 0: leading = spacing / 2
            case perPage: leading = fold.maxX - (fold.leading + CGFloat(perPage) * leftWidth + gaps)
            default: leading = spacing
            }
            item.edgeSpacing = NSCollectionLayoutEdgeSpacing(leading: .fixed(leading), top: nil, trailing: nil, bottom: nil)
            subitems.append(item)
        }
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(estimatedHeight)),
            subitems: subitems
        )
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsetsReference = .layoutMargins
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: -spacing / 2, bottom: 0, trailing: -spacing / 2)
        return section
    }

    /// Box art for categories: three across on the phone, as many as fit at 100 points or more on a
    /// window with no room to waste (130 at accessibility text sizes, so a name keeps its words
    /// whole), and at least 150 on iPad.
    /// `withDetail` makes room for ``CategoryCell``'s line under the name.
    static func categoriesSection(environment: NSCollectionLayoutEnvironment, fold: FoldGrid? = nil, withDetail: Bool = false) -> NSCollectionLayoutSection {
        guard usesCards(environment.traitCollection) else {
            let contentWidth = environment.container.effectiveContentSize.width
            let columns = phoneCategoryColumns(environment)
            let itemWidth = (contentWidth - 18 - CGFloat(columns * 10)) / CGFloat(columns)
            let height = categoryTileHeight(width: itemWidth, traits: environment.traitCollection, withDetail: withDetail) + 10
            let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .absolute(height)
            ))
            item.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 5, bottom: 5, trailing: 5)
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(height)),
                repeatingSubitem: item,
                count: columns
            )
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 9, bottom: 8, trailing: 9)
            return section
        }
        let spacing: CGFloat = 16
        let columns = max(4, columnCount(environment: environment, minimumWidth: 150, spacing: spacing))
        let section = grid(columns: columns, spacing: spacing, estimatedHeight: 260, fold: fold)
        section.interGroupSpacing = 18
        section.contentInsets.top = 8
        section.contentInsets.bottom = 24
        return section
    }

    private static func phoneCategoryColumns(_ environment: NSCollectionLayoutEnvironment) -> Int {
        let contentWidth = environment.container.effectiveContentSize.width
        let minimumWidth: CGFloat = environment.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 130 : 100
        return max(3, min(8, Int((contentWidth - 18) / minimumWidth)))
    }

    /// A category tile's height at `width`: the art, two lines of name and, `withDetail`, the line under them.
    static func categoryTileHeight(width: CGFloat, traits: UITraitCollection, withDetail: Bool) -> CGFloat {
        let detail = withDetail ? CategoryCell.detailFont(compatibleWith: traits).lineHeight.rounded(.up) + 1 : 0
        return (width * 4.0 / 3.0 + categoryNameHeight(traits) + detail).rounded(.up)
    }

    /// Box art on a rail that scrolls sideways, each tile as wide as one in the grid below it would be, so a rail of
    /// categories and the grid read as one size; a little narrower on the phone so the next tile peeks in.
    static func categoryRail(environment: NSCollectionLayoutEnvironment, withDetail: Bool) -> NSCollectionLayoutSection {
        let traits = environment.traitCollection
        let cards = usesCards(traits)
        let contentWidth = environment.container.effectiveContentSize.width
        let width: CGFloat
        if cards {
            let columns = max(4, columnCount(environment: environment, minimumWidth: 150, spacing: 16))
            width = ((contentWidth - 2 * regularMargin - CGFloat(columns - 1) * 16) / CGFloat(columns)).rounded(.down)
        } else {
            let columns = CGFloat(phoneCategoryColumns(environment)) + 0.35
            width = ((contentWidth - 16 - (columns.rounded(.down)) * 10) / columns).rounded(.down)
        }
        let height = categoryTileHeight(width: width, traits: traits, withDetail: withDetail)
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .absolute(height))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = cards ? 16 : 10
        section.orthogonalScrollingBehavior = .continuous
        section.contentInsetsReference = cards ? .layoutMargins : .safeArea
        section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: cards ? 0 : 16, bottom: 20, trailing: cards ? 0 : 16)
        return section
    }

    /// Stream cards on a rail that scrolls sideways, `fraction` of the window's width each within `range`, lined up
    /// with the rows on a phone and the margins on a wider window.
    static func streamRail(environment: NSCollectionLayoutEnvironment, fraction: CGFloat, range: ClosedRange<CGFloat>) -> NSCollectionLayoutSection {
        let cards = usesCards(environment.traitCollection)
        let available = environment.container.effectiveContentSize.width - (cards ? 2 * regularMargin : 32)
        let cardWidth = min(range.upperBound, max(range.lowerBound, (available * fraction).rounded()))
        let height = (cardWidth * 9 / 16).rounded() + 96
        let size = NSCollectionLayoutSize(widthDimension: .absolute(cardWidth), heightDimension: .estimated(height))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = cards ? 16 : 12
        section.orthogonalScrollingBehavior = .continuous
        section.contentInsetsReference = cards ? .layoutMargins : .safeArea
        section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: cards ? 0 : 16, bottom: 22, trailing: cards ? 0 : 16)
        return section
    }

    /// Room under a phone category's box art for two lines of its name and the space around them,
    /// with a point of rounding per line, so "Tidebreaker Tactics" wraps instead of losing its second word.
    private static func categoryNameHeight(_ traits: UITraitCollection) -> CGFloat {
        let font = CategoryCell.nameFont(compatibleWith: traits)
        return (font.lineHeight * 2).rounded(.up) + 2 + CategoryCell.nameSpacing * 2
    }

    static func categoriesLayout(fold: @escaping @MainActor () -> FoldGrid? = { nil }) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { _, environment in
            MainActor.assumeIsolated {
                categoriesSection(environment: environment, fold: fold())
            }
        }
    }

    /// Channel rows (offline follows and favorites, search results): one list on the phone,
    /// side-by-side columns at least 300 points wide on iPad, and two columns in a sideways phone
    /// window, where the list is a grid with room for eight names.
    static func channelRowsSection(environment: NSCollectionLayoutEnvironment, estimatedHeight: CGFloat, fold: FoldGrid? = nil) -> NSCollectionLayoutSection {
        let multiColumn = usesCards(environment.traitCollection) || OrientationCoordinator.isSideways(environment.traitCollection)
        guard multiColumn else {
            let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(estimatedHeight)))
            let group = NSCollectionLayoutGroup.vertical(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(estimatedHeight)),
                subitems: [item])
            return NSCollectionLayoutSection(group: group)
        }
        let spacing: CGFloat = 24
        let columns = max(1, columnCount(environment: environment, minimumWidth: 300, spacing: spacing))
        let section = grid(columns: columns, spacing: spacing, estimatedHeight: estimatedHeight, fold: fold)
        section.interGroupSpacing = 4
        return section
    }

    /// An inset-grouped list (Settings and its sub-screens) that keeps to a readable width on
    /// iPad instead of stretching its rows across a wide window.
    static func readableList(using configuration: UICollectionLayoutListConfiguration) -> UICollectionViewCompositionalLayout {
        readableList { _ in configuration }
    }

    static func readableList(
        configurationForSection configuration: @escaping @MainActor (Int) -> UICollectionLayoutListConfiguration
    ) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { index, environment in
            MainActor.assumeIsolated {
                let section = NSCollectionLayoutSection.list(using: configuration(index), layoutEnvironment: environment)
                applyReadableMeasure(to: section, environment: environment)
                return section
            }
        }
    }

    /// A form keeps to a readable measure on every canvas wide enough to stretch it, whatever its
    /// size class: a foldable's inner display held sideways and an iPad in landscape both have more
    /// room than a row of settings should use. A sideways phone window has 734 points of content and
    /// no height to spare, so it takes the tighter measure rather than a row that runs edge to edge.
    static func applyReadableMeasure(to section: NSCollectionLayoutSection, environment: NSCollectionLayoutEnvironment) {
        let width = environment.container.effectiveContentSize.width
        let measure = OrientationCoordinator.isSideways(environment.traitCollection) ? sidewaysReadableMeasure : readableMeasure
        guard width > measure + 120 else { return }
        let side = ((width - measure) / 2).rounded(.down)
        section.contentInsetsReference = .safeArea
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: side, bottom: 0, trailing: side)
    }

    static let readableMeasure: CGFloat = 700
    static let sidewaysReadableMeasure: CGFloat = 560

    /// Headers follow the section's content insets, so a grid's negative gutter insets are
    /// handed back to the header and its title lines up with the first column.
    static func attachHeader(_ header: NSCollectionLayoutBoundarySupplementaryItem, to section: NSCollectionLayoutSection) {
        header.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: -section.contentInsets.leading, bottom: 0, trailing: -section.contentInsets.trailing)
        section.boundarySupplementaryItems = [header]
    }

    /// How many items of at least `minimumWidth` fit across the content, which on iPad sits
    /// inside 20-point layout margins.
    static func columnCount(environment: NSCollectionLayoutEnvironment, minimumWidth: CGFloat, spacing: CGFloat) -> Int {
        let width = environment.container.effectiveContentSize.width - 2 * regularMargin
        return max(1, Int((width + spacing) / (minimumWidth + spacing)))
    }
}

/// Rebuilds a collection view's sections when the window changes width without changing size
/// class, which a fold, a turn between the two displays and a Split View resize all do.
@MainActor
final class LayoutWidthWatch {
    private var width: CGFloat = 0

    func invalidateIfNeeded(_ collectionView: UICollectionView) {
        let current = collectionView.bounds.width
        guard current > 0, abs(current - width) > 0.5 else { return }
        width = current
        collectionView.collectionViewLayout.invalidateLayout()
    }
}

@MainActor
final class EmptyStateView: UIView {
    private let iconView = UIImageView()
    private let label = UILabel()
    private let retryButton = UIButton(type: .system)
    private let footnoteLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private var actionIdentifier: UIAction.Identifier?

    var onRetry: (() -> Void)? {
        didSet { retryButton.isHidden = onRetry == nil }
    }

    init(symbol: String, message: String) {
        super.init(frame: .zero)
        iconView.image = UIImage(systemName: symbol)
        iconView.tintColor = Theme.secondaryText
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .light)

        label.text = message
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = Theme.secondaryText
        label.textAlignment = .center
        label.numberOfLines = 0

        var configuration = UIButton.Configuration.tinted()
        configuration.title = String(localized: "Retry")
        configuration.cornerStyle = .large
        configuration.baseForegroundColor = Theme.accent
        retryButton.configuration = configuration
        retryButton.isHidden = true
        retryButton.addAction(UIAction { [weak self] _ in self?.onRetry?() }, for: .touchUpInside)

        footnoteLabel.font = .preferredFont(forTextStyle: .footnote)
        footnoteLabel.textColor = Theme.secondaryText
        for text in [label, footnoteLabel] {
            text.adjustsFontForContentSizeCategory = true
            text.maximumContentSizeCategory = .accessibilityMedium
        }
        footnoteLabel.textAlignment = .center
        footnoteLabel.numberOfLines = 0
        footnoteLabel.isHidden = true

        actionButton.isHidden = true

        let stack = UIStackView(arrangedSubviews: [iconView, label, actionButton, footnoteLabel, retryButton])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(20, after: label)
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footnoteLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            wishForRoom(),
        ])

        iconView.isAccessibilityElement = false
        isAccessibilityElement = true
        accessibilityLabel = message
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// As wide as the page lets it be. A message that wrapped is only as wide as its longest line and never learns that the
    /// page has grown around it, so after a turn it kept to the narrow column of an upright phone.
    private func wishForRoom() -> NSLayoutConstraint {
        let wish = widthAnchor.constraint(equalToConstant: 2_000)
        wish.priority = .defaultLow + 10
        return wish
    }

    /// A filled primary button under the message, with an optional smaller note beneath it.
    func setAction(title: String, footnote: String?, handler: @escaping () -> Void) {
        var configuration = UIButton.Configuration.filled()
        configuration.attributedTitle = Self.centeredTitle(title)
        configuration.cornerStyle = .large
        configuration.baseBackgroundColor = Theme.accent
        configuration.baseForegroundColor = .white
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 28)
        actionButton.configuration = configuration
        if let actionIdentifier {
            actionButton.removeAction(identifiedBy: actionIdentifier, for: .touchUpInside)
        }
        let identifier = UIAction.Identifier(UUID().uuidString)
        actionIdentifier = identifier
        actionButton.addAction(UIAction(identifier: identifier) { _ in handler() }, for: .touchUpInside)
        actionButton.isHidden = false
        footnoteLabel.text = footnote
        footnoteLabel.isHidden = footnote == nil
    }

    /// A configuration title wraps left-aligned unless its paragraph style says otherwise, which
    /// shows when a long translation or a large text size breaks the title over two lines.
    private static func centeredTitle(_ title: String) -> AttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakStrategy = .standard
        var attributed = AttributedString(title)
        attributed.paragraphStyle = style
        return attributed
    }

    func setActionEnabled(_ enabled: Bool) {
        actionButton.isEnabled = enabled
    }

    /// Takes the action and the note beneath it away, for a state whose point is that there is
    /// nothing left to do rather than one that offers a way out.
    func hideAction() {
        actionButton.isHidden = true
        footnoteLabel.isHidden = true
    }

    func setMessage(_ message: String) {
        label.text = message
        accessibilityLabel = message
    }

    /// A small note under the message with no button, for a state that is still working and wants to
    /// say how much is left rather than offer an action.
    func setFootnote(_ text: String?) {
        footnoteLabel.text = text
        footnoteLabel.isHidden = text == nil
    }
}

@MainActor
final class StreamListViewModel {
    enum ListKind: Sendable, Equatable {
        case followed(userID: String)
        case top
        case game(id: String)
    }

    let streamsSubject = PassthroughSubject<[LiveStream], Never>()
    let loadingSubject = PassthroughSubject<Bool, Never>()
    let errorSubject = PassthroughSubject<String, Never>()
    let avatarsSubject = PassthroughSubject<Void, Never>()

    private let kind: ListKind
    private let api: TwitchAPIProviding
    private let pageSize: Int
    private static let largestPage = 100

    private var streams: [LiveStream] = []
    private var cursor: String?
    private var hasMore = true
    private var isLoading = false
    private var loadTask: Task<Void, Never>?
    private var generation = 0

    private(set) var avatars: [String: URL] = [:]
    private var avatarTask: Task<Void, Never>?

    init(kind: ListKind, api: TwitchAPIProviding = TwitchAPIClient.shared, pageSize: Int = 25) {
        self.kind = kind
        self.api = api
        self.pageSize = pageSize
    }

    var currentStreams: [LiveStream] { streams }

    func avatarURL(for userID: String) -> URL? { avatars[userID] }

    private func fetchAvatars(for streams: [LiveStream], generation: Int) {
        let missing = streams.map(\.userID).filter { avatars[$0] == nil }
        guard !missing.isEmpty else { return }
        avatarTask?.cancel()
        avatarTask = Task { [weak self] in
            guard let self else { return }
            for start in stride(from: 0, to: missing.count, by: 100) {
                let chunk = Array(missing[start..<min(start + 100, missing.count)])
                guard let users = try? await self.api.users(ids: chunk) else { continue }
                guard !Task.isCancelled, generation == self.generation else { return }
                for user in users where user.profileImageURL != nil {
                    self.avatars[user.id] = user.profileImageURL
                }
                self.avatarsSubject.send(())
            }
        }
    }

    func load() {
        load(count: pageSize)
    }

    /// Reloads the list in place with as many streams as it shows, up to one Helix page of 100, so a refresh keeps the
    /// streams a viewer scrolled down to.
    func refresh() {
        load(count: min(Self.largestPage, max(pageSize, streams.count)))
    }

    /// The streams, the cursor and whether more pages exist change only when the new first page arrives, so a reload
    /// that fails leaves the list scrolling on from where it was.
    private func load(count: Int) {
        loadTask?.cancel()
        avatarTask?.cancel()
        generation += 1
        isLoading = true
        let generation = generation
        loadTask = Task { [weak self] in
            await self?.fetch(replacing: true, count: count, generation: generation)
        }
    }

    func loadMore() {
        guard hasMore, !isLoading, cursor != nil else { return }
        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.fetch(replacing: false, count: self.pageSize, generation: self.generation)
        }
    }

    private func fetch(replacing: Bool, count: Int, generation: Int) async {
        isLoading = true
        loadingSubject.send(true)
        defer {
            if generation == self.generation {
                isLoading = false
                loadingSubject.send(false)
                loadTask = nil
            }
        }
        do {
            let page = try await page(after: replacing ? nil : cursor, count: count)
            guard !Task.isCancelled, generation == self.generation else { return }
            cursor = page.cursor
            hasMore = page.cursor != nil
            if replacing {
                streams = page.items
            } else {
                let known = Set(streams.map(\.id))
                streams.append(contentsOf: page.items.filter { !known.contains($0.id) })
            }
            streamsSubject.send(streams)
            fetchAvatars(for: streams, generation: generation)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, generation == self.generation else { return }
            MidgarLog.notice("Stream list load failed: \(error)", category: .api)
            errorSubject.send(describe(error))
        }
    }

    private func page(after: String?, count: Int) async throws -> Page<LiveStream> {
        switch kind {
        case .followed(let userID):
            return try await api.followedStreams(userID: userID, after: after, first: count)
        case .top:
            return try await api.topStreams(after: after, first: count)
        case .game(let id):
            return try await api.streams(gameID: id, after: after, first: count)
        }
    }

    private func describe(_ error: Error) -> String {
        guard let apiError = error as? APIError else { return String(localized: "Could not load streams") }
        switch apiError {
        case .unauthorized:
            if case .followed = kind { return String(localized: "Sign in to see this") }
            return String(localized: "Couldn't load streams — try again.")
        case .rateLimited: return String(localized: "Slow down — too many requests")
        case .network: return String(localized: "Network error")
        case .timeout: return String(localized: "Request timed out")
        default: return String(localized: "Could not load streams")
        }
    }
}
