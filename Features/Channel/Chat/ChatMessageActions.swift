import UIKit
import EmbrCore

/// What a chat message offers under a secondary click, a long press or VoiceOver: replying, the author's card,
/// copying, and for moderators deleting, a timeout of a chosen length and a ban that asks once more; for anyone
/// else's message, blocking and reporting. The items are the one list of actions, and the alert shows the same
/// list as a sheet where a menu cannot be anchored.
@MainActor
struct ChatMessageActions {
    let message: ChatMessage
    let isOwn: Bool
    let canChat: Bool
    let canModerate: Bool
    let channelLogin: String?
    let viewModel: ChatViewModel
    let onReply: () -> Void
    let onViewProfile: () -> Void
    /// Set when the message is part of a thread, which the menu then offers to open.
    var onViewThread: (() -> Void)?
    /// Set when the streamer read the message aloud on a page that can go back to it.
    var onHearAgain: (() -> Void)?
    /// Set where the message can leave as a picture with a link to the stream it was said in.
    var onShare: (() -> Void)?

    func menu(from host: UIViewController) -> UIMenu {
        let sections = grouped(items(host: host))
        let children: [UIMenuElement]
        if sections.count == 1, let only = sections.first {
            children = menuItems(from: only)
        } else {
            children = sections.map { section in
                UIMenu(options: .displayInline, children: menuItems(from: section))
            }
        }
        return UIMenu(title: message.author.displayName, children: children)
    }

    func present(from host: UIViewController, sourceRect: CGRect) {
        present(items(host: host), title: message.author.displayName, from: host, sourceRect: sourceRect)
    }

    private func items(host: UIViewController) -> [Item] {
        var items: [Item] = []
        if canChat {
            items.append(Item(String(localized: "Reply"), symbol: "arrowshape.turn.up.left") { onReply() })
        }
        if let onViewThread {
            items.append(Item(String(localized: "View Thread"), symbol: "bubble.left.and.text.bubble.right") { onViewThread() })
        }
        if let onHearAgain {
            items.append(Item(String(localized: "Hear It Read"), symbol: "gobackward") { onHearAgain() })
        }
        items.append(Item(String(localized: "View Profile"), symbol: "person.crop.circle") { onViewProfile() })
        let text = message.plainText
        items.append(Item(String(localized: "Copy Message"), symbol: "doc.on.doc") {
            UIPasteboard.general.string = text
            Haptics.selection()
        })
        if let onShare {
            items.append(Item(String(localized: "Share Message", comment: "Title of the page that turns a chat message into a picture"), symbol: "square.and.arrow.up") { onShare() })
        }
        if let translate = translateItem(host: host) {
            items.append(translate)
        }
        if canModerate, !isOwn {
            items.append(contentsOf: moderationItems(from: host).map { item in
                var item = item
                item.section = .moderation
                return item
            })
        }
        if !isOwn {
            for item in [blockItem(), reportItem()] {
                var item = item
                item.section = .safety
                items.append(item)
            }
        }
        return items
    }

    /// Show Original for a translated message; otherwise Translate from the language the words are in, on devices
    /// that can translate and only when it is not the viewer's own.
    private func translateItem(host: UIViewController) -> Item? {
        let message = self.message
        let viewModel = self.viewModel
        if message.translation != nil {
            return Item(String(localized: "Show Original"), symbol: "character.bubble") { viewModel.showOriginal(message) }
        }
        guard ChatTranslator.isSupported,
              let text = TranslatableText.of(message, catalog: viewModel.catalog),
              let source = ChatTranslator.foreignLanguage(of: text, target: ChatTranslator.shared.target) else { return nil }
        let language = ChatTranslator.shared.name(of: source)
        return Item(String(localized: "Translate from \(language)"), symbol: "translate") { [weak host] in
            viewModel.translate(message, presenter: host)
        }
    }

    private func grouped(_ items: [Item]) -> [[Item]] {
        var sections: [[Item]] = []
        for item in items {
            if sections.last?.last?.section == item.section {
                sections[sections.count - 1].append(item)
            } else {
                sections.append([item])
            }
        }
        return sections
    }

    private func moderationItems(from host: UIViewController) -> [Item] {
        let messageID = message.id
        let delete = Item(String(localized: "Delete Message"), symbol: "trash", destructive: true) {
            self.viewModel.deleteMessage(messageID: messageID)
        }
        let choices: [(String, Int)] = [
            (String(localized: "1 minute"), 60),
            (String(localized: "10 minutes"), 600),
            (String(localized: "1 hour"), 3600),
            (String(localized: "1 day"), 86_400),
        ]
        let userID = message.author.id
        let durations = choices.map { title, seconds in
            Item(title) {
                Haptics.notify(.success)
                self.viewModel.timeoutUser(userID: userID, duration: seconds)
            }
        }
        let timeout = Item(
            String(localized: "Time Out @\(message.author.login)"),
            symbol: "clock.badge.xmark",
            children: durations
        )
        let ban = Item(String(localized: "Ban…"), symbol: "hand.raised", destructive: true) { [weak host] in
            guard let host else { return }
            self.confirmBan(from: host)
        }
        return [delete, timeout, ban]
    }

    private func blockItem() -> Item {
        Item(
            String(localized: "Block @\(message.author.login)"),
            symbol: "person.crop.circle.badge.xmark",
            destructive: true
        ) {
            Haptics.notify(.success)
            self.viewModel.block(userID: self.message.author.id, login: self.message.author.login, message: self.message, channelLogin: self.channelLogin)
        }
    }

    private func reportItem() -> Item {
        let reasons = ChatReportReason.allCases.map { reason in
            Item(reason.title, destructive: true) {
                Haptics.notify(.success)
                self.viewModel.report(message: self.message, reason: reason.rawValue, channelLogin: self.channelLogin)
            }
        }
        return Item(
            String(localized: "Report @\(message.author.login)"),
            symbol: "exclamationmark.bubble",
            destructive: true,
            children: reasons
        )
    }

    private func confirmBan(from host: UIViewController) {
        let user = message.author
        let alert = UIAlertController(
            title: String(localized: "Ban @\(user.login)?"),
            message: String(localized: "They can't chat here until a moderator unbans them."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Ban"), style: .destructive) { [viewModel] _ in
            Haptics.notify(.warning)
            viewModel.banUser(userID: user.id)
        })
        host.present(alert, animated: true)
    }

    private func menuItems(from items: [Item]) -> [UIMenuElement] {
        items.map { item in
            if item.children.isEmpty {
                return UIAction(
                    title: item.title,
                    image: item.symbol.flatMap { UIImage(systemName: $0) },
                    attributes: item.destructive ? .destructive : []
                ) { _ in item.action?() }
            }
            return UIMenu(
                title: item.title,
                image: item.symbol.flatMap { UIImage(systemName: $0) },
                options: item.destructive ? .destructive : [],
                children: menuItems(from: item.children)
            )
        }
    }

    private func present(_ items: [Item], title: String, from host: UIViewController, sourceRect: CGRect) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for item in items {
            let style: UIAlertAction.Style = item.destructive ? .destructive : .default
            if item.children.isEmpty {
                sheet.addAction(UIAlertAction(title: item.title, style: style) { _ in item.action?() })
            } else {
                sheet.addAction(UIAlertAction(title: item.title, style: style) { [weak host] _ in
                    guard let host else { return }
                    self.present(item.children, title: item.title, from: host, sourceRect: sourceRect)
                })
            }
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = host.view
            popover.sourceRect = sourceRect
        }
        host.present(sheet, animated: true)
    }

    @MainActor
    private struct Item {
        enum Section {
            case primary
            case moderation
            case safety
        }

        let title: String
        let symbol: String?
        let destructive: Bool
        let action: (() -> Void)?
        let children: [Item]
        var section: Section = .primary

        init(
            _ title: String,
            symbol: String? = nil,
            destructive: Bool = false,
            action: (() -> Void)? = nil,
            children: [Item] = []
        ) {
            self.title = title
            self.symbol = symbol
            self.destructive = destructive
            self.action = action
            self.children = children
        }
    }
}
