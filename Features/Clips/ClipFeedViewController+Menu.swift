import EmbrCore
import UIKit

/// The clip feed's menus and what they do: playback speed, player settings, copying a clip's link and reporting a clip.
extension ClipFeedViewController {
    func updateMoreMenu() {
        moreButton.menu = makeMoreMenu()
    }

    private func quickSpeedActions() -> [UIAction] {
        ClipPlayerWindow.quickRates.map { speed in
            UIAction(title: ClipSpeedText.title(speed), state: players.rate == speed ? .on : .off) { [weak self] _ in
                self?.players.setRate(speed)
                Haptics.selection()
            }
        }
    }

    func makeSpeedMenu() -> UIMenu {
        let settings = UIAction(
            title: String(localized: "Player Settings…", comment: "Clip feed menu, opens player settings"),
            image: UIImage(systemName: "slider.horizontal.3")
        ) { [weak self] _ in
            self?.presentPlayerSettings()
        }
        return UIMenu(children: [
            settings,
            UIMenu(title: String(localized: "Playback Speed", comment: "Clip feed menu"), options: .displayInline, children: quickSpeedActions()),
        ])
    }

    private func makeMoreMenu() -> UIMenu {
        let speedsMenu = UIMenu(title: String(localized: "Playback Speed", comment: "Clip feed menu"), children: quickSpeedActions())
        let settings = UIAction(
            title: String(localized: "Player Settings…", comment: "Clip feed menu, opens player settings"),
            image: UIImage(systemName: "slider.horizontal.3")
        ) { [weak self] _ in
            self?.presentPlayerSettings()
        }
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
        var sections: [UIMenuElement] = [speedsMenu, settings]
        if let clip = currentClip {
            sections.insert(LibraryActions.saveAction(clip, library: library) { [weak self] in self?.libraryChanged(announcing: clip.id) }, at: 0)
        }
        if let link = currentClip.flatMap({ channelLink?($0) }) {
            sections.append(UIAction(title: String(localized: "Open Channel"), image: UIImage(systemName: "person.crop.square")) { [weak self] _ in
                self?.onOpenChannel?(link)
            })
        }
        sections.append(UIMenu(title: "", options: .displayInline, children: links + [report]))
        return UIMenu(children: sections)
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
