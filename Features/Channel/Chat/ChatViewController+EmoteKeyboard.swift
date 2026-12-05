import UIKit

extension ChatViewController {
    /// Lets the composer's emote keyboard rise to the top of the chat: it learns how much room there is, and the
    /// composer is lifted by however far the keyboard stands above the height the system still reports for it.
    func wireRaisableEmoteKeyboard() {
        composer.emoteKeyboardExpandedHeight = { [weak self] in
            self?.roomForRaisedEmoteKeyboard() ?? 0
        }
        composer.onEmoteKeyboardLift = { [weak self] lift in
            guard let self, let bottom = self.composerKeyboardBottom, bottom.constant != -lift else { return }
            bottom.constant = -lift
            self.view.layoutIfNeeded()
        }
    }

    /// The room a raised emote keyboard may take: everything under the top of the chat, which sits just under the
    /// picture, except what the composer and the moderation bar need above the keyboard.
    private func roomForRaisedEmoteKeyboard() -> CGFloat {
        guard let window = view.window else { return 0 }
        let chatTop = view.convert(CGPoint.zero, to: window).y
        let bar = moderationBar.isHidden ? 0 : moderationBar.bounds.height
        return window.bounds.height - chatTop - composer.bounds.height - bar
    }
}
