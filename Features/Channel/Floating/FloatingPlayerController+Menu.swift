import UIKit

/// What a press and hold on the player offers.
extension FloatingPlayerController: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let channel = PlaybackSession.shared.channel else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.menu(for: channel)
        }
    }

    private func menu(for channel: PlaybackSession.Channel) -> UIMenu {
        let audioOnly = PlaybackSession.shared.isAudioOnly
        let fold = foldAction.map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak self] _ in
                guard let self else { return }
                Haptics.selection()
                self.setFolded(self.restsOpen)
            }
        }
        return UIMenu(children: [
            UIAction(title: String(localized: "Open Channel"), image: UIImage(systemName: "arrow.up.forward.app")) { [weak self] _ in
                Haptics.selection()
                self?.onExpand?()
            },
            UIAction(
                title: audioOnly ? String(localized: "Show Video") : String(localized: "Audio Only"),
                image: UIImage(systemName: audioOnly ? "tv" : "speaker.wave.2"),
                state: audioOnly ? .on : .off
            ) { [weak self] _ in
                Haptics.selection()
                guard let player = self?.attached else { return }
                player.setAudioOnly(!audioOnly)
                self?.updateAudioAppearance()
            },
            fold,
            UIAction(title: String(localized: "Close Player"), image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
                Haptics.impact(.medium)
                self?.dismissSession()
            }
        ].compactMap { $0 })
    }
}
