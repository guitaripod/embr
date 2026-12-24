import UIKit
import EmbrCore

extension SearchViewController {
    enum Section: Int, Hashable, CaseIterable {
        case recent
        case jumpBackIn
        case forYou
        case yourCategories
        case rising
        case browse
        case refine
        case yours
        case channels
        case liveIn
        case categories

        var isHome: Bool { rawValue <= Section.browse.rawValue }
    }

    /// A category as one section shows it: with who is watching, or how far it climbed.
    struct CategoryTile: Hashable {
        let category: GameCategory
        let section: Section
        var viewers: Int? = nil
        let detail: String?
        let badge: String?
        let badgeAccessibility: String?
    }

    enum Item: Hashable {
        case recent(String)
        case stream(LiveStream, Section)
        case channel(RankedChannel, Section)
        case category(CategoryTile)
        case refine(SearchRefineState)
    }
}

/// How each part of Search lays out and what its header says: rails that scroll sideways at home, lists and grids
/// under a search.
@MainActor
enum SearchLayout {
    typealias Section = SearchViewController.Section

    static func section(_ section: Section, scope: SearchScope, environment: NSCollectionLayoutEnvironment, fold: FoldGrid?) -> NSCollectionLayoutSection {
        let grid = StreamListLayout.usesCards(environment.traitCollection)
        let layoutSection: NSCollectionLayoutSection
        switch section {
        case .recent:
            return recentSection(grid: grid)
        case .refine:
            return refineSection(grid: grid)
        case .jumpBackIn:
            layoutSection = StreamListLayout.streamRail(environment: environment, fraction: 0.62, range: 220...300)
        case .forYou:
            layoutSection = StreamListLayout.spotlightRail(environment: environment)
        case .yourCategories, .rising:
            layoutSection = StreamListLayout.categoryRail(environment: environment, withDetail: true)
        case .browse:
            layoutSection = StreamListLayout.categoriesSection(environment: environment, fold: fold)
        case .categories where scope == .all:
            layoutSection = StreamListLayout.categoryRail(environment: environment, withDetail: true)
        case .categories:
            layoutSection = StreamListLayout.categoriesSection(environment: environment, fold: fold, withDetail: true)
        case .liveIn:
            layoutSection = StreamListLayout.streamsSection(environment: environment, fold: fold)
        case .yours, .channels:
            guard grid else {
                var config = UICollectionLayoutListConfiguration(appearance: .plain)
                config.backgroundColor = .clear
                config.headerMode = .supplementary
                let list = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
                list.contentInsetsReference = .safeArea
                list.contentInsets.bottom = 8
                return list
            }
            layoutSection = StreamListLayout.channelRowsSection(environment: environment, estimatedHeight: 60, fold: fold)
            layoutSection.contentInsets.bottom = 16
        }
        if isRail(section, scope: scope) {
            layoutSection.boundarySupplementaryItems = [headerItem()]
            layoutSection.supplementaryContentInsetsReference = .safeArea
        } else {
            StreamListLayout.attachHeader(headerItem(), to: layoutSection)
        }
        return layoutSection
    }

    /// Rows that scroll sideways, whose headers keep to the rail's own insets.
    static func isRail(_ section: Section, scope: SearchScope) -> Bool {
        section == .jumpBackIn || section == .forYou || section == .yourCategories || section == .rising
            || (section == .categories && scope == .all)
    }

    private static func refineSection(grid: Bool) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsetsReference = grid ? .layoutMargins : .safeArea
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: grid ? 0 : 16, bottom: 4, trailing: grid ? 0 : 16)
        return section
    }

    /// Recent searches as capsules on a rail that scrolls sideways, lined up with the headers.
    private static func recentSection(grid: Bool) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .estimated(120), heightDimension: .estimated(34))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 8
        section.orthogonalScrollingBehavior = .continuous
        section.contentInsetsReference = grid ? .layoutMargins : .safeArea
        section.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: grid ? 0 : 16, bottom: 14, trailing: grid ? 0 : 16)
        section.supplementaryContentInsetsReference = .safeArea
        section.boundarySupplementaryItems = [headerItem()]
        return section
    }

    private static func headerItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(36)),
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
    }

    static func title(for section: Section, popular: Bool, spotlight: String?) -> String {
        switch section {
        case .recent: return String(localized: "Recent Searches")
        case .jumpBackIn: return String(localized: "Live From Your Channels")
        case .forYou: return popular ? String(localized: "Popular Now") : String(localized: "For You")
        case .yourCategories: return String(localized: "Your Categories")
        case .rising: return String(localized: "Rising on Twitch")
        case .browse: return String(localized: "Browse Categories")
        case .yours: return String(localized: "Your Channels")
        case .channels: return String(localized: "Channels")
        case .liveIn: return String(localized: "Live in \(spotlight ?? "")")
        case .categories: return String(localized: "Categories")
        case .refine: return ""
        }
    }

    /// The line under a header that says why its row is there.
    static func subtitle(for section: Section, popular: Bool) -> String? {
        switch section {
        case .forYou:
            return popular
                ? String(localized: "The biggest streams in your language")
                : String(localized: "New channels in the categories you watch")
        case .yourCategories: return String(localized: "From what you watch, most watched first")
        case .rising: return String(localized: "Climbing Twitch's top categories today")
        default: return nil
        }
    }
}
