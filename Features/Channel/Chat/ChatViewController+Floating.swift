import Combine
import EmbrCore
import UIKit

/// The chat as picture in picture shows it: always at its newest message, wherever the viewer reads in the list.
extension ChatViewController: FloatingChatSource {
    var floatingChanges: AnyPublisher<Void, Never> {
        viewModel.snapshotSubject.map { _ in () }.merge(with: viewModel.catalogSubject.map { _ in () }).eraseToAnyPublisher()
    }

    func floatingMessages(_ count: Int) async -> [ChatMessage] {
        await viewModel.store.newestShown(count)
    }

    var floatingLook: FloatingChatLook {
        FloatingChatLook(traits: view.traitCollection, catalog: catalog, badges: viewModel.badgeCatalog, login: currentUserLogin)
    }
}
