import UIKit

extension NSDiffableDataSourceSnapshot {
    /// The items a list may redraw in place when this snapshot replaces `previous`: those already shown that stay in
    /// the section they were in. UIKit asks the cell provider for the existing cell when it reconfigures, and a
    /// provider that picks its registration by section hands back another one for an item that moved, which aborts the
    /// app. A moved item is dequeued afresh by the update itself.
    func reconfigurableItems(since previous: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>) -> [ItemIdentifierType] {
        itemIdentifiers.filter { item in
            guard let before = previous.sectionIdentifier(containingItem: item) else { return false }
            return before == sectionIdentifier(containingItem: item)
        }
    }
}
