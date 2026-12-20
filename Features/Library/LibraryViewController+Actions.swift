import UIKit
import EmbrCore
import MidgarCore

/// What a tap and a press do in the Library: a clip plays in a feed of the shelf's clips, a video opens where the
/// viewer left it, and each card's menu keeps, lets go of, shares or opens its channel.
extension LibraryViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .chip(let chip):
            guard chip.channelID != chosenChannelID else { return }
            chosenChannelID = chip.channelID
            Haptics.selection()
            render(animated: true)
        case .clip(let saved):
            Haptics.selection()
            playClips(from: shownClips.firstIndex(of: saved) ?? 0, shuffled: false)
        case .progress(let entry):
            Haptics.selection()
            open(entry.video, resuming: true)
        case .fresh(let video):
            Haptics.selection()
            open(video, resuming: true)
        case .video(let saved):
            Haptics.selection()
            open(saved.video, resuming: true)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let source = collectionView.cellForItem(at: indexPath)
        switch item {
        case .chip:
            return nil
        case .clip(let saved):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.menu(for: saved.clip, source: source)
            }
        case .progress(let entry):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.menu(for: entry.video, source: source, inProgress: true)
            }
        case .fresh(let video):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.menu(for: video, source: source, inProgress: false)
            }
        case .video(let saved):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.menu(for: saved.video, source: source, inProgress: self?.library.continueWatching.contains { $0.id == saved.id } ?? false)
            }
        }
    }

    private func menu(for clip: Clip, source: UIView?) -> UIMenu {
        let play = UIAction(title: String(localized: "Play", comment: "Library: plays a saved clip"), image: UIImage(systemName: "play.fill")) { [weak self] _ in
            guard let self else { return }
            self.playClips(from: self.shownClips.firstIndex { $0.id == clip.id } ?? 0, shuffled: false)
        }
        let channel = UIAction(title: String(localized: "Open Channel"), image: UIImage(systemName: "person.crop.square")) { [weak self] _ in
            self?.openChannel(id: clip.broadcasterID, name: clip.broadcasterName, login: nil)
        }
        let links = [
            LibraryActions.shareAction(LibraryActions.link(of: clip), from: self, sourceView: source),
            LibraryActions.copyLinkAction(LibraryActions.link(of: clip)),
        ].compactMap { $0 }
        var remove = LibraryActions.saveAction(clip, library: library)
        remove = UIAction(title: remove.title, image: remove.image, attributes: .destructive) { [weak library] _ in
            guard let library else { return }
            LibraryActions.toggle(clip, library: library)
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: [play, channel]),
            UIMenu(options: .displayInline, children: links),
            UIMenu(options: .displayInline, children: [remove]),
        ])
    }

    private func menu(for video: VideoOnDemand, source: UIView?, inProgress: Bool) -> UIMenu {
        var opening: [UIMenuElement] = []
        if inProgress, let position = library.progress[video.id]?.position {
            opening.append(UIAction(
                title: String(localized: "Resume at \(ClipTime.string(max(0, position - VideoResume.rewind)))", comment: "Library: continues a video"),
                image: UIImage(systemName: "play.fill")) { [weak self] _ in
                    self?.open(video, resuming: true)
                })
            opening.append(UIAction(title: String(localized: "Start Over", comment: "Library: plays a video from the beginning"), image: UIImage(systemName: "backward.end.fill")) { [weak self] _ in
                self?.open(video, resuming: false)
            })
        } else {
            opening.append(UIAction(title: String(localized: "Play", comment: "Library: plays a saved clip"), image: UIImage(systemName: "play.fill")) { [weak self] _ in
                self?.open(video, resuming: true)
            })
        }
        opening.append(UIAction(title: String(localized: "Open Channel"), image: UIImage(systemName: "person.crop.square")) { [weak self] _ in
            self?.openChannel(id: video.userID, name: video.userName, login: video.userLogin)
        })
        let links = [
            LibraryActions.shareAction(LibraryActions.link(of: video), from: self, sourceView: source),
            LibraryActions.copyLinkAction(LibraryActions.link(of: video)),
        ].compactMap { $0 }
        var keeping: [UIMenuElement] = [LibraryActions.watchLaterAction(video, library: library)]
        if inProgress {
            keeping.append(UIAction(
                title: String(localized: "Remove from Continue Watching", comment: "Library: forgets where the viewer left a video"),
                image: UIImage(systemName: "xmark.circle"), attributes: .destructive) { [weak library] _ in
                    library?.clearProgress(videoID: video.id)
                    Haptics.notify(.warning)
                })
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: opening),
            UIMenu(options: .displayInline, children: links),
            UIMenu(options: .displayInline, children: keeping),
        ])
    }

    /// Plays the shelf's clips as a feed from `index`, or all of them in a random order.
    func playClips(from index: Int, shuffled: Bool) {
        guard !shownClips.isEmpty else { return }
        let clips = shuffled ? shownClips.map(\.clip).shuffled() : shownClips.map(\.clip)
        let feed = ClipFeedViewController(clips: clips, startIndex: shuffled ? 0 : index, pager: nil)
        feed.channelLink = { clip in
            ClipChannelLink(id: clip.broadcasterID, login: clip.broadcasterName.lowercased(), name: clip.broadcasterName, isLive: false)
        }
        feed.onOpenChannel = { [weak self, weak feed] link in
            feed?.dismiss(animated: true) {
                self?.openChannel(id: link.id, name: link.name, login: nil)
            }
        }
        MidgarLog.info("library plays \(clips.count) saved clips\(shuffled ? " shuffled" : "") from \(index)", category: .playback)
        present(feed, animated: true)
    }

    /// Opens a past broadcast, where the viewer left it when `resuming`, from the beginning when not.
    func open(_ video: VideoOnDemand, resuming: Bool) {
        if !resuming { library.clearProgress(videoID: video.id) }
        navigationController?.pushViewController(VODViewController(vod: video), animated: true)
    }

    /// Opens a channel by id. A clip names its channel but not its login, so the login is asked of Twitch first, and
    /// the channel's name stands in when that fails.
    func openChannel(id: String, name: String, login: String?) {
        let push = { [weak self] (login: String) in
            let channel = ChannelInfo(
                id: id, broadcasterLogin: login, broadcasterName: name, gameID: "", gameName: "", title: "", language: "")
            self?.navigationController?.pushViewController(ChannelViewController(channel: channel), animated: true)
        }
        if let login, !login.isEmpty {
            push(login)
            return
        }
        Task {
            let found = try? await AppContainer.shared.api.users(ids: [id]).first?.login
            push(found ?? name.lowercased())
        }
    }
}
