import EmbrCore
import UIKit

/// The clip feed's menus and what they do: playback speed, copying a clip's link and reporting a clip.
extension ClipFeedViewController {
    func updateMoreMenu() {
        moreButton.menu = makeMoreMenu()
    }

    private func makeMoreMenu() -> UIMenu {
        let speeds = Self.speeds.map { speed in
            UIAction(title: speedTitle(speed), state: players.rate == speed ? .on : .off) { [weak self] _ in
                self?.players.setRate(speed)
                Haptics.selection()
                self?.updateMoreMenu()
            }
        }
        let speedsMenu = UIMenu(title: String(localized: "Playback Speed", comment: "Clip feed menu"), children: speeds)
        let copy = UIAction(title: String(localized: "Copy Link", comment: "Clip feed menu"), image: UIImage(systemName: "link")) { [weak self] _ in
            guard let self, let clip = self.currentClip else { return }
            self.copyLink(clip)
        }
        let open = UIAction(
            title: String(localized: "Open on Twitch", comment: "Clip feed menu"),
            image: UIImage(systemName: "arrow.up.forward.app")
        ) { [weak self] _ in
            guard let self, let url = self.currentClip?.url else { return }
            self.openWebLink(url)
        }
        let links = currentClip?.url == nil ? [copy] : [copy, open]
        let report = UIAction(
            title: String(localized: "Report Clip", comment: "Clip feed menu"),
            image: UIImage(systemName: "flag"),
            attributes: .destructive
        ) { [weak self] _ in
            guard let self, let clip = self.currentClip else { return }
            self.report(clip)
        }
        var sections: [UIMenuElement] = [speedsMenu]
        if let link = currentClip.flatMap({ channelLink?($0) }) {
            sections.append(UIAction(title: String(localized: "Open Channel"), image: UIImage(systemName: "person.crop.square")) { [weak self] _ in
                self?.onOpenChannel?(link)
            })
        }
        sections.append(UIMenu(title: "", options: .displayInline, children: links + [report]))
        return UIMenu(children: sections)
    }

    private func speedTitle(_ speed: Float) -> String {
        switch speed {
        case 0.5: String(localized: "0.5×", comment: "Clip feed playback speed")
        case 1: String(localized: "1×", comment: "Clip feed playback speed")
        case 1.5: String(localized: "1.5×", comment: "Clip feed playback speed")
        default: String(localized: "2×", comment: "Clip feed playback speed")
        }
    }

    func copyLink(_ clip: Clip) {
        guard let url = clip.url ?? URL(string: "https://clips.twitch.tv/\(clip.id)") else { return }
        UIPasteboard.general.url = url
        Haptics.notify(.success)
    }

    /// Sends the clip to Embr's review queue and takes it out of the feed and every clip list on this device
    /// (App Store Guideline 1.2), moving on to the next clip.
    func report(_ clip: Clip) {
        hidden.hide(clip.id)
        Task {
            await ReportClient.shared.submit(
                WorkerAPI.ReportRequest(
                    channel: clip.broadcasterName,
                    messageID: "clip:\(clip.id)",
                    authorID: nil,
                    authorLogin: clip.creatorName,
                    reason: "Clip reported",
                    text: clip.title
                )
            )
        }
        Haptics.notify(.success)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Clip reported and hidden.", comment: "VoiceOver announcement after reporting a clip"))
        guard let index = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        clips.remove(at: index)
        players.keep(only: Set(neighbourhood(of: min(currentIndex, max(clips.count - 1, 0))).map(\.id)))
        collectionView.deleteItems(at: [IndexPath(item: index, section: 0)])
        guard !clips.isEmpty else {
            close()
            return
        }
        let next = min(index, clips.count - 1)
        currentIndex = -1
        collectionView.layoutIfNeeded()
        collectionView.contentOffset = metrics.isCarousel
            ? CGPoint(x: metrics.offset(for: next), y: 0)
            : CGPoint(x: 0, y: CGFloat(next) * collectionView.bounds.height)
        activate(next)
    }
}
