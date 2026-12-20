import UIKit
import EmbrCore

extension ChannelViewController {
    /// Keeps the chat's beam the one this visit shows: the member's own, today's taste, the standard one, or none.
    func observeBeam() {
        ChatBeamStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.applyBeam() }
            .store(in: &cancellables)
    }

    func applyBeam() {
        chatController?.setBeam(ChatBeamStore.shared.beam(for: self))
    }

    /// Chat Beam in the chat menu, which opens its sheet over the stream.
    var beamMenuAction: UIAction {
        UIAction(title: String(localized: "Chat Beam"), image: UIImage(systemName: "light.beacon.max")) { [weak self] _ in
            self?.presentBeamSheet()
        }
    }

    func presentBeamSheet() {
        let messages = chatController?.beamPreviewMessages ?? []
        let catalog = chatController?.catalog ?? EmoteCatalog()
        present(ChatBeamViewController.sheet(visit: self, messages: messages, catalog: catalog, from: self), animated: true)
    }
}
