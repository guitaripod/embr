import AVKit
import EmbrCore
import UIKit

/// Picture in picture with the chat in it, where the page has one: the window then shows what `FloatingPicture` draws
/// instead of the player's own layer.
extension HLSVideoPlayer {
    /// Whether picture in picture runs on a picture with the chat in it.
    var floatsWithChat: Bool { isPictureInPictureActive && drawsWindow }

    /// Has the stream float with `chat`, or as the picture alone when there is none. A window that is open already takes the
    /// chat in or lets it go; one that shows the player's own layer stays as it is until it is closed.
    /// `place` puts the window's layer on the page.
    func float(
        with chat: FloatingChatSource?, _ arrangement: FloatingLayout.Arrangement, buttons: FloatingPicture.Buttons, place: (UIView) -> Void
    ) {
        if isPictureInPictureActive {
            guard drawsWindow, let floating else { return }
            floating.arrangement = arrangement
            floating.setChat(chat)
            return
        }
        guard let chat, AVPictureInPictureController.isPictureInPictureSupported() else { return floatAlone() }
        let picture = floating ?? FloatingPicture(player: player, arrangement: arrangement, images: AppContainer.shared.images)
        picture.arrangement = arrangement
        picture.buttons = buttons
        picture.setChat(chat)
        guard floating == nil else { return }
        floating = picture
        place(picture.stage)
        renewPictureInPicture()
    }

    private func floatAlone() {
        guard let floating else { return }
        floating.end()
        floating.stage.removeFromSuperview()
        self.floating = nil
        renewPictureInPicture()
    }

    /// The stream plays, stands still or loads. iOS 18 hears whether a stream plays only while picture in picture is made
    /// for it, and by that alone decides whether a window opens as the viewer leaves, so it is made anew when that changes.
    func floatingPlayback() {
        guard let floating else { return }
        let stands = player.timeControlStatus == .paused
        guard stands != floating.wasMadeStanding, player.timeControlStatus != .waitingToPlayAtSpecifiedRate, !isPictureInPictureActive else {
            return floating.tellPlayback()
        }
        renewPictureInPicture()
    }

    /// The viewer is about to leave the app, so the window needs frames of the stream as it opens.
    func getReadyToFloat() {
        guard playbackIntended, !isAudioOnly, !playsElsewhere, canStartPictureInPicture else { return }
        floating?.begin()
    }

    /// Opens the window for a viewer who asks for it on the page. The system refuses a layer that has shown nothing yet, so
    /// the window waits for its first picture, which a stream that stands still gets as well.
    func openWindow() {
        guard let floating, drawsWindow, canStartPictureInPicture, !playsElsewhere, !isPictureInPictureActive else { return startPictureInPicture() }
        floating.begin()
        floating.whenShown { [weak self] in
            guard let self else { return }
            drawsWindow ? startPictureInPicture() : floatingCalledOff()
        }
    }

    /// The window opens: it has the picture from now on, and the page shows what the system puts in its place.
    func floatingBegan() {
        guard let floating else { return }
        floating.isCalledBack = false
        floating.begin()
        playerView.isHidden = true
        capForWindow(true)
    }

    /// The window is open and may take its whole height.
    func floatingOpened() {
        floating?.opened()
    }

    /// The window closes over its page, with the stream alone in it on its way back.
    func floatingLands() {
        floating?.isLanding = true
    }

    /// The window is gone. What it showed last stands under the player until the player has a frame of its own, unless it was
    /// closed over another app, where nobody sees the page.
    func floatingEnded() {
        capForWindow(false)
        guard let floating else { return }
        floating.isCalledBack = false
        playerView.isHidden = false
        guard floating.isRunning, UIApplication.shared.applicationState != .background else {
            floating.end()
            return floating.isLanding = false
        }
        playerView.whenReady { [weak self, weak floating] in
            guard let self, let floating, !self.isPictureInPictureActive else { return }
            floating.end()
            floating.isLanding = false
        }
    }

    /// The viewer came back before a window opened, or none did.
    func floatingCalledOff() {
        guard let floating, floating.isRunning, !isPictureInPictureActive, !floating.isLanding else { return }
        floating.end()
    }
}
