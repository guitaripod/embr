import EmbrCore
import UIKit

/// The list of what was said, as the page opens it and as the list asks about it.
extension SubtitleController {
    /// Opens the list beside the player, or puts it away.
    func showList() {
        if let list { return list.dismiss(animated: true) }
        guard let page, page.view.window != nil, page.presentedViewController == nil else { return }
        let card = SaidListViewController(subtitles: self).inCard(beside: page.overlay.captionButton, over: page)
        list = card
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
