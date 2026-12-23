import EmbrCore
import UIKit

/// The list of what was said, as the page opens it and as the list asks about it.
extension SubtitleController {
    /// Opens the list beside the picture, or puts it away.
    func showList() { showCard { SaidListViewController(subtitles: $0) } }

    /// The same for the look of the subtitles, which the ones on the picture wear while it is open.
    func showLook() { showCard { SubtitleLookViewController(subtitles: $0) } }

    /// One card at a time: another takes its place, and the one that is open goes when it is asked for again.
    private func showCard<Content: UIViewController>(_ content: @escaping (SubtitleController) -> Content) {
        if let open = card {
            card = nil
            let goes = open.viewControllers.first is Content
            open.dismiss(animated: true) { [weak self] in
                if !goes { self?.showCard(content) }
            }
            return
        }
        guard let page, page.view.window != nil, page.presentedViewController == nil else { return }
        let bar = barWithoutPicture()
        let card = PictureCard(content(self), beside: bar?.button ?? page.overlay.captionButton, under: bar?.view ?? page.view, of: page)
        self.card = card
        page.present(card, animated: true)
    }

    /// What keeps the list from going on, in the words the picture would say it in.
    var notice: PlayerPill.Content? {
        let status = listening.status.value
        return status == .starting ? nil : SubtitleCopy.pill(for: status, asked: true)
    }

    /// Where the times in the list begin: with the stream, or with the recording of it once that is known, so they are
    /// the same as in the past broadcast later. Nil when nobody knows, and then the list tells the time of day.
    var start: Double? {
        guard let page, page.source.isLive else { return 0 }
        return page.rewinding?.recordingStart ?? streamStart()
    }

    func time(of moment: Double) -> String {
        guard let start else { return Date(timeIntervalSince1970: moment).formatted(date: .omitted, time: .shortened) }
        let seconds = max(0, moment - start).rounded(.down)
        return Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    /// The same for VoiceOver: "2 hours, 13 minutes, 5 seconds".
    func spokenTime(of moment: Double) -> String {
        guard let start else { return time(of: moment) }
        return Duration.seconds(max(0, moment - start).rounded(.down)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}
