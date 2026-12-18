import UIKit
import EmbrCore

extension ChatViewController {
    /// The thread a message belongs to, or nil for a message nobody answered that answers nothing.
    func threadID(of message: ChatMessage) -> String? {
        if let indexed = viewModel.presence.threads.threadID(of: message.id) { return indexed }
        guard let reply = message.reply else { return nil }
        return reply.threadParentMessageID.flatMap { $0.isEmpty ? nil : $0 } ?? reply.parentMessageID
    }

    /// Opens a message's thread where the device has room for it: beside the message as a popover in a wide window,
    /// an edge-attached card beside the stream on a phone held sideways, and a sheet that leaves the stream showing
    /// at half height on a phone held upright.
    func presentThread(for message: ChatMessage, from source: UIView?) {
        guard let rootID = threadID(of: message) else { return }
        Haptics.selection()
        let thread = ChatThreadViewController(
            viewModel: viewModel,
            rootID: rootID,
            images: images,
            canReply: !isAnonymous && !isReadOnly,
            currentUserLogin: currentUserLogin
        )
        let navigation = UINavigationController(rootViewController: thread)
        thread.onTapUser = { [weak self, weak navigation] user, message in
            self?.presentUserCard(for: user, message: message, over: navigation)
        }
        thread.onTapLink = { [weak self, weak navigation] url in
            navigation?.dismiss(animated: true) {
                guard let self else { return }
                self.delegate?.chatViewController(self, didTapLink: url)
            }
        }
        navigation.preferredContentSize = CGSize(width: 420, height: min(640, (view.window?.bounds.height ?? 800) * 0.8))
        if traitCollection.horizontalSizeClass == .regular, let source, source.window != nil {
            navigation.modalPresentationStyle = .popover
            if let popover = navigation.popoverPresentationController {
                popover.sourceView = source
                popover.sourceRect = source.bounds
                popover.permittedArrowDirections = [.left, .right, .up, .down]
                configureSheet(popover.adaptiveSheetPresentationController)
            }
        } else {
            navigation.modalPresentationStyle = .pageSheet
            if let sheet = navigation.sheetPresentationController {
                configureSheet(sheet)
            }
        }
        present(navigation, animated: true)
    }

    private func configureSheet(_ sheet: UISheetPresentationController) {
        sheet.detents = [.medium(), .large()]
        sheet.prefersGrabberVisible = true
        sheet.prefersEdgeAttachedInCompactHeight = true
        sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true
        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
    }

    #if DEBUG
    /// Opens the thread of the newest reply in chat, for captures (`SHOT_THREAD`).
    func presentThreadForScreenshot() {
        guard let reply = appliedRows.last(where: { $0.message.reply != nil })?.message else { return }
        let cell = collectionView.visibleCells.first { ($0 as? MessageCell)?.message?.id == reply.id }
        presentThread(for: reply, from: cell)
    }
    #endif
}
