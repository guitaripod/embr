import UIKit
import EmbrCore
import MidgarCore

extension ChatViewController {
    /// Opens a chatter's card for their name in a message, from the message's actions, or from the In Chat list, over
    /// whatever sheet asked for it.
    func presentUserCard(for user: ChatUser, message: ChatMessage?, over presenter: UIViewController? = nil) {
        Haptics.selection()
        let isSelf = user.login.lowercased() == currentUserLogin?.lowercased()
        let card = ChatUserCardViewController(
            context: ChatUserCardViewController.Context(
                user: user,
                message: message,
                channelLogin: broadcasterLogin,
                canChat: !isAnonymous && !isReadOnly,
                canModerate: canModerate && user.login.lowercased() != broadcasterLogin?.lowercased(),
                isSelf: isSelf
            ),
            viewModel: viewModel
        )
        card.onMention = { [weak self] user in
            self?.mention(user)
        }
        card.onOpenProfile = { [weak self] user in
            guard let self else { return }
            self.dismissPeople {
                self.delegate?.chatViewController(self, didTapUsername: user)
            }
        }
        (presenter ?? self).present(card, animated: true)
    }

    /// Opens the list of who is in chat, in a sheet; tapping someone there opens their card on top of it.
    func presentChatters() {
        guard let channelLogin = broadcasterLogin else { return }
        Haptics.selection()
        Task { [weak self] in
            guard let self else { return }
            let channelID = await self.viewModel.channelID
            let viewer = self.isAnonymous ? nil : await AuthService.shared.currentUser()
            let canListLurkers = self.canModerate && (viewer?.scopes.contains("moderator:read:chatters") == true || Self.demoListsLurkers)
            let list = ChattersViewController(
                context: ChattersViewController.Context(
                    channelID: channelID,
                    channelLogin: channelLogin,
                    viewerID: viewer?.id,
                    canListLurkers: canListLurkers,
                    badges: self.viewModel.badgeCatalog
                ),
                presence: self.viewModel.presence
            )
            let sheet = list.inSheet()
            list.onSelect = { [weak self, weak sheet] user in
                self?.presentUserCard(for: user, message: nil, over: sheet)
            }
            if !self.isAnonymous, !self.isReadOnly {
                list.onMention = { [weak self] user in self?.mention(user) }
            }
            MidgarLog.info("chatters opened: \(self.viewModel.presence.roster.count) seen, lurkers \(canListLurkers)", category: .chat)
            self.present(sheet, animated: true)
        }
    }

    /// Puts @name in the composer once every sheet in front of the chat has gone.
    private func mention(_ user: ChatUser) {
        dismissPeople { [weak self] in
            guard let self else { return }
            self.composer.insertMention(user.login)
            self.focusComposer()
        }
    }

    private func dismissPeople(then action: @escaping () -> Void) {
        guard presentedViewController != nil else {
            action()
            return
        }
        dismiss(animated: true, completion: action)
    }

    #if DEBUG
    /// Opens the In Chat list, for a screenshot, and then the card of the named chatter over it; `busiest` picks
    /// whoever has said the most.
    func presentChattersForScreenshot(openCardOf login: String?, everyone: Bool, scrollToEnd: Bool) {
        canModerate = canModerate || ScreenshotHarness.moderates
        presentChatters()
        if everyone {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                let list = (self?.presentedViewController as? UINavigationController)?.viewControllers.first
                (list as? ChattersViewController)?.showEveryoneForScreenshot(scrollToEnd: scrollToEnd)
            }
        }
        guard let login = login?.lowercased() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, let sheet = self.presentedViewController else { return }
            let everyone = self.viewModel.presence.roster.sections().flatMap(\.chatters)
            let pick = login == "busiest"
                ? everyone.filter { $0.role != .bot }.max { $0.messageCount < $1.messageCount }
                : everyone.first { $0.user.login.lowercased() == login }
            guard let pick else { return }
            self.presentUserCard(for: pick.user, message: nil, over: sheet)
        }
    }
    #endif

    /// A demo viewer is signed in without Twitch's scopes, so a posed moderator still sees everyone connected.
    private static var demoListsLurkers: Bool {
        #if DEBUG
        DemoWorld.isActive
        #else
        false
        #endif
    }
}
