import EmbrCore
import UIKit

/// The chat in the stream's picture in picture window.
extension VideoViewController {
    /// The page's chat is there to float with the stream, or no longer.
    func setFloatingChat(_ chat: FloatingChatSource?) {
        floatingChat = chat
        settleFloating()
    }

    func settleFloating() {
        guard !didTeardownPlayer, isViewLoaded, let hls = player as? HLSVideoPlayer else { return }
        let arrangement = isAudioOnly ? nil : store.current.floatingChat.arrangement
        overlay.setPictureInPictureMenu(floatingChat == nil ? nil : floatingMenu)
        hls.float(with: arrangement == nil ? nil : floatingChat, arrangement ?? .pictureOnly, buttons: floatingButtons) { [unowned self] stage in
            stage.frame = player.view.frame
            mirror.insertSubview(stage, belowSubview: player.view)
        }
    }

    private var floatingButtons: FloatingPicture.Buttons {
        FloatingPicture.Buttons(
            play: { [weak self] in self?.playOn() },
            pause: { [weak self] in self?.player.pause() },
            skip: { [weak self] in self?.skip(by: $0, flashes: false) }
        )
    }

    func observeFloating() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(viewerLeaves), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(deviceLocks), name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
        center.addObserver(self, selector: #selector(deviceUnlocks), name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    }

    @objc private func viewerLeaves() {
        guard streamActive, view.window != nil else { return }
        (player as? HLSVideoPlayer)?.getReadyToFloat()
    }

    @objc private func deviceLocks() {
        (player as? HLSVideoPlayer)?.floating?.setDark(true)
    }

    @objc private func deviceUnlocks() {
        (player as? HLSVideoPlayer)?.floating?.setDark(false)
    }

    /// Where the chat stands in the window, under a press on the button that opens it.
    private var floatingMenu: UIMenu {
        let choices = UIDeferredMenuElement.uncached { [store] complete in
            let chosen = store.current.floatingChat
            complete(FloatingChatChoice.allCases.map { choice in
                UIAction(title: choice.title, image: UIImage(systemName: choice.symbol), state: choice == chosen ? .on : .off) { _ in
                    Haptics.selection()
                    store.update { $0.floatingChat = choice }
                }
            })
        }
        return UIMenu(title: String(localized: "Chat in Picture in Picture"), children: [choices])
    }
}

extension FloatingChatChoice {
    /// Where the chat goes, nil for a picture alone.
    var arrangement: FloatingLayout.Arrangement? {
        switch self {
        case .below: .below
        case .beside: .beside
        case .off: nil
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .below: "rectangle.split.1x2"
        case .beside: "rectangle.split.2x1"
        case .off: "rectangle"
        }
    }
}

#if DEBUG
extension VideoViewController {
    /// `SHOT_PIPAT=<seconds>` floats the picture there and `SHOT_PIPBACKAT=<seconds>` brings it back, while
    /// `SHOT_PIPCHAT=below|beside|off` says where its chat goes, which is saved as the viewer's choice.
    func poseFloatingIfAsked() {
        if let choice = ScreenshotRouter.option("PipChat").flatMap(FloatingChatChoice.init(rawValue:)) { store.update { $0.floatingChat = choice } }
        if let at = ScreenshotRouter.option("PipAt").flatMap(Double.init) {
            ScreenshotRouter.after(at) { [weak self] in (self?.player as? HLSVideoPlayer)?.startPictureInPicture() }
        }
        if let at = ScreenshotRouter.option("PipBackAt").flatMap(Double.init) {
            ScreenshotRouter.after(at) { [weak self] in (self?.player as? HLSVideoPlayer)?.stopPictureInPicture() }
        }
    }
}
#endif
