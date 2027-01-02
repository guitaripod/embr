import UIKit

/// The page while a TV plays its stream, by AirPlay or a cable: chat has it to itself on a phone.
extension ChannelViewController {
    /// A TV taking the picture gets the video, even from audio only, and keeps it through chat only; losing it while the
    /// page shows only chat stops the stream, as chat only does on this device.
    func applyExternalRoute(_ route: ExternalRoute?) {
        guard route != mode.externalRoute else { return }
        let isSmall = !OrientationCoordinator.usesTabletLayout(for: view.bounds.size)
        mode.setExternalRoute(route, onSmallPage: isSmall)
        if mode.leavesPageToChat { prefersFullscreen = false }
        updateChatOnlyButton()
        if route != nil, mode.audioOnly { videoController?.setAudioOnly(false) }
        if mode.chatOnly { videoController?.setStreamActive(mode.streamPlays) }
        applyLayoutAnimated()
    }

    /// Gives the page to chat or brings the player back to it. While a TV plays the stream that lasts only as long as it does.
    func showChatAlone(_ alone: Bool) {
        guard mode.setChatAloneOnTV(alone) else { return setChatOnly(alone) }
        prefersFullscreen = false
        Haptics.selection(store)
        updateChatOnlyButton()
        applyLayoutAnimated()
    }

    /// Chat waits for the picture on the TV, offered only while there is one.
    var matchTVAction: UIAction {
        let isOn = store.current.chatMatchesTVEnabled
        return UIAction(title: String(localized: "Match Chat to TV"), image: UIImage(systemName: "clock.arrow.trianglehead.2.counterclockwise.rotate.90"), state: isOn ? .on : .off) { [weak self] _ in
            Haptics.selection()
            self?.store.update { $0.chatMatchesTV = isOn ? false : nil }
        }
    }
}
