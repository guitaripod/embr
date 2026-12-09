import EmbrCore
import MidgarCore
import UIKit

/// The parts of a clip feed that only exist when it is the Clips room rather than a sheet opened
/// from a channel: the end card, the room's own bar, and the debug hooks a capture uses.
extension ClipFeedViewController {
    func buildTrailer() {
        guard let trailer = room?.trailer else { return }
        let card = ClipFeedTrailerView(trailer: trailer)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.isHidden = true
        view.addSubview(card)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -24),
        ])
        trailerView = card
    }

    /// Shows the end of the tape on its last clip, and only there. The card is reworded every time it
    /// appears, because what the room can offer next changes as the sweep covers more channels.
    func updateTrailer() {
        guard let trailerView else { return }
        let atEnd = currentIndex >= clips.count - 1 && (exhausted || !(pager?.hasMore ?? false))
        if atEnd, let trailer = trailerProvider?() {
            trailerView.apply(trailer)
        }
        guard trailerView.isHidden != atEnd else { return }
        trailerView.isHidden = !atEnd
        if atEnd { Haptics.impact(.light) }
    }

    /// The room's bar fades with the page it belongs to, so one tap gives the picture the window and
    /// the next brings everything back.
    func setRoomChromeVisible(_ visible: Bool) {
        guard room != nil else { return }
        let views: [UIView] = [titleLabel, freshnessLabel, exitButton, muteButton, moreButton, orderControl]
        guard views.first?.alpha != (visible ? 1 : 0) else { return }
        let change = {
            for view in views { view.alpha = visible ? 1 : 0 }
        }
        if Motion.reduced {
            change()
        } else {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState], animations: change)
        }
    }

    #if DEBUG
    /// Swipes through the feed on a timer so a frame watch measures a run of clips rather than one
    /// still frame.
    func runSwipeLoopForScreenshot(count: Int, interval: TimeInterval) {
        Task { [weak self] in
            guard let self else { return }
            for _ in 0..<count {
                guard self.move(by: 1) else { break }
                try? await Task.sleep(for: .seconds(interval))
            }
            MidgarLog.info("clip swipe loop stopped at \(self.currentIndex) of \(self.clips.count)", category: .playback)
        }
    }

    /// Jumps to the last clip of the tape with paging closed for a capture of the end card.
    func goToEndForScreenshot() {
        guard !clips.isEmpty else { return }
        exhausted = true
        let last = clips.count - 1
        center(on: last, animated: false)
        activate(last)
    }
    #endif
}
