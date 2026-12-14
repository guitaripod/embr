import UIKit

/// Carries the picture and the chat across the switch between the page and the full-screen stage. The two live in
/// different view trees, so animating the switch itself moved the video into a stage that had never been laid out:
/// the picture vanished for a few frames and then slid down from the window's top edge. Here the switch happens at
/// once, both panes are put back where they were on screen, and only their frames animate to the new places.
extension ChannelViewController {

    /// Where the picture and the chat sit on screen, in the page's own coordinates.
    struct PanePlacement {
        let video: CGRect
        let chat: CGRect?
    }

    static let fullscreenTransitionDuration: TimeInterval = 0.42

    /// Switches the iPad page into or out of full screen with the picture growing from, or shrinking to, the place
    /// it held.
    func animateFullscreenSwitch() {
        let wasFullscreen = isVideoFullscreen
        let from = currentPanePlacement()
        UIView.performWithoutAnimation {
            applyLayout()
            view.layoutIfNeeded()
        }
        guard !Motion.reduced, view.window != nil, let from, !from.video.isEmpty else { return }
        if isVideoFullscreen, !wasFullscreen {
            poseStage(from: from)
        } else if !isVideoFullscreen, wasFullscreen {
            posePage(from: from)
        } else {
            return
        }
        UIView.animate(
            withDuration: Self.fullscreenTransitionDuration,
            delay: 0,
            usingSpringWithDamping: 1,
            initialSpringVelocity: 0,
            options: [.allowUserInteraction, .beginFromCurrentState],
            animations: settlePanes
        )
    }

    private func currentPanePlacement() -> PanePlacement? {
        guard mode.showsVideo else { return nil }
        if isVideoFullscreen, fullscreenStageView.superview != nil {
            let chat = fullscreenStageView.chatPane
            return PanePlacement(
                video: fullscreenStageView.videoPane.convert(fullscreenStageView.videoPane.bounds, to: view),
                chat: chat.isHidden || chat.alpha == 0 ? nil : chat.convert(chat.bounds, to: view)
            )
        }
        return PanePlacement(
            video: videoContainer.convert(videoContainer.bounds, to: view),
            chat: chatContainer.isHidden ? nil : chatContainer.convert(chatContainer.bounds, to: view)
        )
    }

    /// Puts the stage's panes where the page showed the picture and the chat a moment ago.
    private func poseStage(from: PanePlacement) {
        fullscreenStageView.videoPane.frame = view.convert(from.video, to: fullscreenStageView)
        fullscreenStageView.videoPane.layoutIfNeeded()
        let chatPane = fullscreenStageView.chatPane
        if let chat = from.chat, !chatPane.isHidden {
            chatPane.frame = view.convert(chat, to: fullscreenStageView)
            chatPane.layoutIfNeeded()
        }
    }

    /// Puts the page's picture and chat column where the stage showed them a moment ago, the picture over the chat
    /// while it shrinks back into its place.
    private func posePage(from: PanePlacement) {
        guard let column = videoContainer.superview else { return }
        videoContainer.frame = view.convert(from.video, to: column)
        videoContainer.layoutIfNeeded()
        if let chat = from.chat, let stack = chatContainer.superview {
            chatContainer.frame = view.convert(chat, to: stack)
            chatContainer.layoutIfNeeded()
        }
        containerStack.bringSubviewToFront(mainColumn)
    }

    private func settlePanes() {
        if fullscreenStageView.superview != nil {
            fullscreenStageView.setNeedsLayout()
            fullscreenStageView.layoutIfNeeded()
        }
        mainColumn.setNeedsLayout()
        containerStack.setNeedsLayout()
        view.layoutIfNeeded()
    }
}
