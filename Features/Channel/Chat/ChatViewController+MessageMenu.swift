import UIKit

/// A secondary click and a long press open the same menu, exactly where the message sits. The interaction lives on the
/// chat's own upright view rather than on the list, which runs upside down: UIKit moves a menu's preview in the
/// coordinates of the view that holds the interaction, so on the list the lifted message flew in mirrored from the
/// far side of the chat.
extension ChatViewController: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = messageIndexPath(at: location),
              let id = dataSource.itemIdentifier(for: indexPath),
              let row = rowsByID[id] else { return nil }
        let cell = collectionView.cellForItem(at: indexPath)
        if let cell = cell as? MessageCell, cell.holdsTarget(at: view.convert(location, to: cell.contentView)) { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { [weak self, weak cell] _ in
            guard let self else { return nil }
            return self.messageActions(for: row.message, cell: cell).menu(from: self)
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        menuLift(for: configuration)?.preview()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        guard let lift = messageLift, lift.identifier == configuration.identifier as? String else { return nil }
        return lift.preview()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        guard let lift = messageLift else { return }
        lift.end(with: animator) { [weak self, weak lift] in
            guard let self, self.messageLift === lift else { return }
            self.messageLift = nil
        }
    }

    /// The message under a point of the chat, only where the list itself is what the finger touches.
    private func messageIndexPath(at location: CGPoint) -> IndexPath? {
        guard collectionView.frame.contains(location),
              let hit = view.hitTest(location, with: nil), hit.isDescendant(of: collectionView) else { return nil }
        return collectionView.indexPathForItem(at: view.convert(location, to: collectionView))
    }

    /// The one lifted card for the menu being opened, made on the first ask and handed back for the way back.
    private func menuLift(for configuration: UIContextMenuConfiguration) -> MessageMenuLift? {
        guard let id = configuration.identifier as? String else { return nil }
        if let lift = messageLift, lift.identifier == id { return lift }
        messageLift?.remove()
        guard let indexPath = dataSource.indexPath(for: id),
              let cell = collectionView.cellForItem(at: indexPath) as? MessageCell else { return nil }
        messageLift = MessageMenuLift(cell: cell, identifier: id, in: view)
        return messageLift
    }
}
