import Testing
import UIKit

@testable import Embr

/// A list redraws only the items that stay in their section: an item that moves from a section of cards to one of rows
/// would otherwise be reconfigured through the wrong registration, which UIKit answers by aborting the app.
struct SnapshotReconfigureTests {
    private enum Section: Hashable { case fresh, live, offline }

    private static func snapshot(_ layout: [Section: [String]]) -> NSDiffableDataSourceSnapshot<Section, String> {
        var snapshot = NSDiffableDataSourceSnapshot<Section, String>()
        for section in [Section.fresh, .live, .offline] {
            guard let items = layout[section], !items.isEmpty else { continue }
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        return snapshot
    }

    @Test func keepsItemsThatStayInTheirSection() {
        let before = Self.snapshot([.fresh: ["a"], .live: ["b", "c"]])
        let after = Self.snapshot([.fresh: ["a"], .live: ["b", "c", "d"]])
        #expect(after.reconfigurableItems(since: before) == ["a", "b", "c"])
    }

    @Test func dropsAnItemThatAgedOutOfFresh() {
        let before = Self.snapshot([.fresh: ["a", "b"], .live: ["c"]])
        let after = Self.snapshot([.fresh: ["b"], .live: ["a", "c"]])
        #expect(after.reconfigurableItems(since: before) == ["b", "c"])
    }

    @Test func dropsAnItemThatWentLive() {
        let before = Self.snapshot([.live: ["a"], .offline: ["b", "c"]])
        let after = Self.snapshot([.live: ["a", "b"], .offline: ["c"]])
        #expect(after.reconfigurableItems(since: before) == ["a", "c"])
    }

    @Test func dropsItemsThatAreNew() {
        let before = Self.snapshot([:])
        let after = Self.snapshot([.live: ["a", "b"]])
        #expect(after.reconfigurableItems(since: before).isEmpty)
    }
}
