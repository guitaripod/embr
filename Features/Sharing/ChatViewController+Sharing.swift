import EmbrCore
import UIKit

/// A message leaves chat as a picture with its emotes, along with the link to where it was said.
extension ChatViewController {
    /// What Share Message does for a message, or nil where the chat has no page to lead to or the message is only a notice or
    /// was taken down.
    func shareAction(for message: ChatMessage) -> (() -> Void)? {
        guard let pageToShare, message.moderation == .visible, !message.fragments.isEmpty else { return nil }
        return { [weak self] in
            guard let self else { return }
            ChatPictureViewController.present(self.scene(endingWith: message, page: pageToShare(message)), from: self)
        }
    }

    func scene(endingWith message: ChatMessage, page: SharePage) -> ChatPictureViewController.Scene {
        let said = appliedRows.lazy.map(\.message).filter { $0.moderation == .visible && !$0.fragments.isEmpty }
        let before = said.prefix { $0.id != message.id }.suffix((ChatPictureViewController.lengths.max() ?? 1) - 1)
        let isListed = rowsByID[message.id] != nil
        return ChatPictureViewController.Scene(
            messages: (isListed ? Array(before) : []) + [message], catalog: viewModel.catalog, badges: viewModel.badgeCatalog, page: page)
    }
}
