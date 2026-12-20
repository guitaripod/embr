import UIKit
import EmbrCore

/// The Library's shelves: rails of video cards that scroll sideways, a row of channel chips, and grids of clips and
/// videos, all on the layout margins so every shelf's title lines up with its first card.
extension LibraryViewController {
    func makeLayout() -> UICollectionViewCompositionalLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 6
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
            MainActor.assumeIsolated {
                guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else {
                    return Self.grid(environment: environment)
                }
                let layout: NSCollectionLayoutSection
                switch section {
                case .continueWatching, .fresh:
                    layout = Self.rail(environment: environment)
                case .clipChannels:
                    layout = Self.chips()
                case .clips, .watchLater:
                    layout = Self.grid(environment: environment)
                }
                if self.hasHeader(section) {
                    let header = NSCollectionLayoutBoundarySupplementaryItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)),
                        elementKind: LibraryHeaderView.elementKind, alignment: .top)
                    StreamListLayout.attachHeader(header, to: layout)
                }
                return layout
            }
        }, configuration: configuration)
    }

    /// Every shelf has a title, except the clips when the channel chips above them already carry it.
    private func hasHeader(_ section: Section) -> Bool {
        guard section == .clips else { return true }
        return dataSource?.snapshot().indexOfSection(.clipChannels) == nil
    }

    /// How many cards a grid row holds: two on an upright phone, as many of at least 200 points as fit on a phone
    /// on its side and 240 on a wider window.
    static func columns(environment: NSCollectionLayoutEnvironment) -> Int {
        let width = environment.container.effectiveContentSize.width - environment.container.effectiveContentInsets.leading
            - environment.container.effectiveContentInsets.trailing
        let sideways = OrientationCoordinator.isSideways(environment.traitCollection)
        let cards = StreamListLayout.usesCards(environment.traitCollection)
        guard cards || sideways else { return width > 700 ? 3 : 2 }
        let minimum: CGFloat = cards ? 240 : 200
        return max(2, Int((width - 40 + 16) / (minimum + 16)))
    }

    private static func spacing(_ environment: NSCollectionLayoutEnvironment) -> CGFloat {
        StreamListLayout.usesCards(environment.traitCollection) ? 18 : 12
    }

    static func grid(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let columns = columns(environment: environment)
        let spacing = spacing(environment)
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0 / CGFloat(columns)), heightDimension: .estimated(190)))
        item.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: spacing / 2, bottom: 0, trailing: spacing / 2)
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(190)),
            repeatingSubitem: item, count: columns)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = spacing + 6
        section.contentInsetsReference = .layoutMargins
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: -spacing / 2, bottom: 22, trailing: -spacing / 2)
        return section
    }

    /// Video cards on a rail: most of an upright phone's width so the next one peeks in, and the width of a grid
    /// card on a wider window.
    static func rail(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let container = environment.container
        let width = container.effectiveContentSize.width - container.effectiveContentInsets.leading - container.effectiveContentInsets.trailing
        let spacing = spacing(environment)
        let wide = StreamListLayout.usesCards(environment.traitCollection) || OrientationCoordinator.isSideways(environment.traitCollection)
        let cardWidth: CGFloat
        if wide {
            let columns = CGFloat(max(2, columns(environment: environment) - 1)) + 0.3
            cardWidth = ((width - 40 - spacing * columns.rounded(.down)) / columns).rounded(.down)
        } else {
            cardWidth = min(320, ((width - 32) * 0.72).rounded(.down))
        }
        let size = NSCollectionLayoutSize(widthDimension: .absolute(cardWidth), heightDimension: .estimated(cardWidth * 9 / 16 + 56))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = spacing
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.contentInsetsReference = .layoutMargins
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 22, trailing: 0)
        return section
    }

    static func chips() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .estimated(90), heightDimension: .estimated(36))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 8
        section.orthogonalScrollingBehavior = .continuous
        section.contentInsetsReference = .layoutMargins
        section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 2, trailing: 0)
        return section
    }
}
