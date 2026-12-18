import UIKit
import EmbrCore
import MidgarCore

extension ChannelViewController: ChatViewControllerDelegate {
    func chatViewController(_ controller: ChatViewController, didTapUsername user: ChatUser) {
        Haptics.selection()
        let profile = ProfileSheetViewController(login: user.login, navigator: navigationController)
        SheetShape.prepare(profile, from: self)
        present(profile, animated: true)
    }

    func chatViewController(_ controller: ChatViewController, didTapEmote emote: Emote) {
        MidgarLog.debug("Tapped emote \(emote.name)", category: .ui)
    }

    func chatViewController(_ controller: ChatViewController, didTapLink url: URL) {
        openWebLink(url)
    }

    func chatViewController(_ controller: ChatViewController, didRequestReplyTo message: ChatMessage) {
        controller.beginReply(to: message)
    }

    func chatViewControllerWillCompose(_ controller: ChatViewController) {
        videoController?.setPictureInPictureSuspended(true)
    }

    func chatViewController(_ controller: ChatViewController, isComposing: Bool) {
        guard isComposing != isChatComposing else { return }
        isChatComposing = isComposing
        if !isComposing { videoController?.setPictureInPictureSuspended(false) }
        let state = currentLayout
        let hidesInfo = !state.showsInfo || composingCollapsesInfo(state)
        let changes = {
            Self.setArranged(self.infoView, hidden: hidesInfo)
            self.infoView.alpha = hidesInfo ? 0 : 1
            self.eventCard.alpha = isComposing ? 0 : 1
            self.eventBackdrop.alpha = isComposing ? 0 : 1
            self.view.layoutIfNeeded()
        }
        eventCard.isUserInteractionEnabled = !isComposing
        eventBackdrop.isUserInteractionEnabled = !isComposing
        guard !Motion.reduced else {
            changes()
            return
        }
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
        applyFullscreenChat(state)
    }

    func chatViewControllerDidRequestLogin(_ controller: ChatViewController) {
        guard let anchor = view.window else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.auth.login(presentationAnchor: anchor)
                LiveAlertsPrompt.offerAfterSignIn(from: self)
            } catch {
                MidgarLog.notice("channel chat login failed: \(error)", category: .auth)
            }
        }
    }
}

extension ChannelViewController: EscapeDismissing {
    var canDismissWithEscape: Bool { chatController?.isSearching == true }

    func dismissWithEscape() {
        chatController?.dismissSearch()
    }
}
