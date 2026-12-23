import EmbrCore
import MidgarCore
import UIKit

/// Opens a shared page in Embr itself: a clip in the clip player, a past broadcast at its moment, a category's page, a lineup
/// as its channels, each with what a friend wrote on the link over it.
@MainActor
extension DeepLinkRouter {
    func open(_ link: SharedLink, saying lines: [SharedLine] = [], from root: RootTabBarController) async {
        if case .channel(let login) = link {
            await clear(root)
            await open(login: login, saying: lines, from: root)
            return
        }
        do {
            guard let opening = try await opening(for: link, from: root) else {
                MidgarLog.notice("shared page \(link.path) is gone", category: .app)
                presentGone(from: root)
                return
            }
            await clear(root)
            SharedNoteView.show(lines, on: opening.page, over: opening.show())
        } catch {
            MidgarLog.notice("shared page \(link.path) did not open: \(error)", category: .app)
            presentGone(from: root)
        }
    }

    /// Follows a link typed or pasted in one of Embr's own fields.
    static func open(_ link: SharedLink, saying lines: [SharedLine], from controller: UIViewController) {
        guard let root = controller.tabBarController as? RootTabBarController else { return }
        Task { await DeepLinkRouter().open(link, saying: lines, from: root) }
    }

    private struct Opening {
        let page: SharePage
        /// Brings the page up and names the controller it is on.
        let show: () -> UIViewController
    }

    private func opening(for link: SharedLink, from root: RootTabBarController) async throws -> Opening? {
        switch link {
        case .channel:
            return nil
        case .clip(let slug, _):
            guard let clip = try await api.clips(ids: [slug]).first else { return nil }
            return Opening(page: .clip(clip)) { [self] in play(clip, from: root) }
        case .video(let id, let moment):
            guard let video = try await api.videos(ids: [id]).first else { return nil }
            return Opening(page: .video(video, at: moment.map(TimeInterval.init))) { [self] in
                shown(VODViewController(vod: video, startingAt: moment.map(TimeInterval.init)), from: root)
            }
        case .category(let slug):
            guard let category = await DetailLoader.shared.category(slug: slug) else { return nil }
            return Opening(page: .category(slug: slug, name: category.name, artwork: nil)) { [self] in
                shown(GameDetailViewController(category: category), from: root)
            }
        case .lineup(let logins):
            return Opening(page: SharePage(link: link, title: String(localized: "Lineup", comment: "A list of channels a friend sent"))) { [self] in
                shown(LineupViewController(logins: logins), from: root)
            }
        }
    }

    private func shown(_ page: UIViewController, from root: RootTabBarController) -> UIViewController {
        push(page, from: root)
        return page
    }

    private func play(_ clip: Clip, from root: RootTabBarController) -> UIViewController {
        let feed = ClipFeedViewController(clips: [clip], startIndex: 0, pager: nil)
        feed.channelLink = { clip in
            ClipChannelLink(id: clip.broadcasterID, login: clip.broadcasterName.lowercased(), name: clip.broadcasterName, isLive: false)
        }
        feed.onOpenChannel = { [weak root, weak feed] link in
            feed?.dismiss(animated: true) {
                guard let root else { return }
                Task {
                    let api = AppContainer.shared.api
                    guard let channel = try? await api.channelInfo(broadcasterID: link.id) else { return }
                    DeepLinkRouter().push(ChannelViewController(channel: channel), from: root)
                }
            }
        }
        root.present(feed, animated: true)
        return feed
    }

    /// Puts away whatever stands over the room, so the page opens in front of the viewer and not behind a sheet.
    private func clear(_ root: RootTabBarController) async {
        guard root.presentedViewController != nil else { return }
        await withCheckedContinuation { continuation in
            root.dismiss(animated: true) { continuation.resume() }
        }
    }

    private func presentGone(from root: RootTabBarController) {
        let alert = UIAlertController(
            title: String(localized: "Can't Open This Link", comment: "Title when a shared clip, video or category does not open"),
            message: String(localized: "It may be gone from Twitch, or Twitch can't be reached right now.", comment: "Why a shared clip, video or category does not open"),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        root.topmostPresented.present(alert, animated: true)
    }
}
