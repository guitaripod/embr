import EmbrCore
import LinkPresentation
import MidgarCore
import UIKit

/// The one way anything leaves Embr: the system's share sheet with the thing's page at embr.midgarcorp.cc, plus a chat
/// message to send along with the channel's own emotes, and the Twitch link for whoever wants that instead.
@MainActor
enum ShareSheet {
    /// - Parameters:
    ///   - lines: the chat the link carries, already written.
    ///   - sender: the name a lineup goes out under.
    ///   - anchor: the button or cell the sheet points at in a wide window; the middle of the page without one.
    static func present(
        _ page: SharePage,
        lines: [SharedLine] = [],
        sender: String? = nil,
        from host: UIViewController,
        anchor: (any UIPopoverPresentationControllerSourceItem)? = nil,
        rect: CGRect? = nil
    ) {
        let url = page.link.url(lines: lines, from: sender)
        var activities: [UIActivity] = []
        if page.room != nil, lines.isEmpty { activities.append(ShareActivity(.message)) }
        if let twitch = page.link.twitchURL { activities.append(ShareActivity(.twitchLink(twitch))) }
        let sheet = UIActivityViewController(activityItems: [SharePageItem(url: url, page: page, images: AppContainer.shared.images)], applicationActivities: activities)
        sheet.completionWithItemsHandler = { [weak host] activity, completed, _, _ in
            guard completed, let activity else { return }
            MidgarLog.info("shared \(page.link.path) with \(lines.count) lines through \(activity.rawValue)", category: .ui)
            guard activity == ShareActivity.messageType, let host else { return }
            ShareComposerViewController.present(for: page, from: host)
        }
        point(sheet, at: anchor, rect: rect, in: host)
        host.present(sheet, animated: true)
    }

    /// "Share" for any menu, pointing at `anchor` when the window is wide.
    static func action(_ page: SharePage, from host: UIViewController, anchor: UIView? = nil) -> UIAction {
        UIAction(title: String(localized: "Share", comment: "Clip feed button"), image: UIImage(systemName: "square.and.arrow.up")) { [weak host, weak anchor] _ in
            guard let host else { return }
            present(page, from: host, anchor: anchor?.window == nil ? nil : anchor)
        }
    }

    static func copyAction(_ page: SharePage) -> UIAction {
        UIAction(title: String(localized: "Copy Link", comment: "Clip feed menu"), image: UIImage(systemName: "link")) { _ in
            copy(page)
        }
    }

    static func copy(_ page: SharePage) {
        UIPasteboard.general.url = page.link.url()
        Haptics.notify(.success)
    }

    static func point(_ sheet: UIActivityViewController, at anchor: (any UIPopoverPresentationControllerSourceItem)?, rect: CGRect? = nil, in host: UIViewController) {
        guard let popover = sheet.popoverPresentationController else { return }
        if let view = anchor as? UIView, let rect {
            popover.sourceView = view
            popover.sourceRect = rect
        } else if let anchor {
            popover.sourceItem = anchor
        } else {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
    }
}

/// A shared page as the share sheet's one item: its address for every app, its title for a mail's subject, and its picture at
/// the sheet's head at once instead of after the site has answered.
private nonisolated final class SharePageItem: NSObject, UIActivityItemSource {
    private let url: URL
    private let page: SharePage
    private let images: ImageLoading

    init(url: URL, page: SharePage, images: ImageLoading) {
        self.url = url
        self.page = page
        self.images = images
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { url }

    func activityViewController(_ controller: UIActivityViewController, itemForActivityType activity: UIActivity.ActivityType?) -> Any? { url }

    func activityViewController(_ controller: UIActivityViewController, subjectForActivityType activity: UIActivity.ActivityType?) -> String { page.title }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.originalURL = url
        metadata.url = url
        metadata.title = page.title
        if let artwork = page.artwork { metadata.imageProvider = provider(for: artwork) }
        return metadata
    }

    private func provider(for artwork: URL) -> NSItemProvider {
        if let cached = images.cachedImage(for: artwork) { return NSItemProvider(object: cached) }
        let provider = NSItemProvider()
        let images = images
        provider.registerObject(ofClass: UIImage.self, visibility: .all) { finish in
            let reply = Reply(finish)
            Task { reply.finish(await images.image(for: artwork, targetScale: 2), nil) }
            return nil
        }
        return provider
    }

    /// Carries the provider's answer across to the task that loads the picture; it is called once.
    private struct Reply: @unchecked Sendable {
        let finish: (UIImage?, (any Error)?) -> Void

        init(_ finish: @escaping (UIImage?, (any Error)?) -> Void) { self.finish = finish }
    }
}

/// What Embr adds to the share sheet's list.
private final class ShareActivity: UIActivity {
    enum Kind {
        case message
        case twitchLink(URL)
    }

    static let messageType = UIActivity.ActivityType("com.guitaripod.embr.share.message")
    private static let twitchType = UIActivity.ActivityType("com.guitaripod.embr.share.twitch")

    private let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
        super.init()
    }

    override class var activityCategory: UIActivity.Category { .action }

    override var activityType: UIActivity.ActivityType? {
        switch kind {
        case .message: Self.messageType
        case .twitchLink: Self.twitchType
        }
    }

    override var activityTitle: String? {
        switch kind {
        case .message: String(localized: "Add a Chat Message", comment: "Share sheet: write a line with the channel's emotes that goes with the link")
        case .twitchLink: String(localized: "Copy Twitch Link", comment: "Share sheet: the twitch.tv link instead of Embr's")
        }
    }

    override var activityImage: UIImage? {
        switch kind {
        case .message: UIImage(systemName: "face.smiling")
        case .twitchLink: UIImage(systemName: "link")
        }
    }

    override func canPerform(withActivityItems activityItems: [Any]) -> Bool { true }

    override func perform() {
        if case .twitchLink(let url) = kind {
            UIPasteboard.general.url = url
            MainActor.assumeIsolated { Haptics.notify(.success) }
        }
        activityDidFinish(true)
    }
}
