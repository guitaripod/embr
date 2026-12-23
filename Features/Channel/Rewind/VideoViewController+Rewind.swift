import Combine
import EmbrCore
import MidgarCore
import UIKit

/// Going back in a live stream, from the page's side: the scrub bar, the skips, the way back to live and the part a pause
/// made the viewer miss.
extension VideoViewController {
    /// Where a live picture stood when it was paused, and when that was.
    struct PausedPart {
        let moment: Double
        let at: Date
    }

    static let skip: TimeInterval = 10
    /// A shorter pause missed nothing worth going back for.
    private static let missedFrom: TimeInterval = 10
    private static let missedStay: TimeInterval = 12
    /// The stream plays before anything else is asked of the network.
    private static let findsRecordingAfter: TimeInterval = 2

    var rewinding: Rewinding? { source.isLive ? player as? Rewinding : nil }
    /// Whether the picture is back in the live stream instead of at its end.
    var isBehind: Bool { rewinding?.isBehind == true }
    /// Whether the picture can be moved, with the skips, a double tap or the arrow keys.
    var isSeekable: Bool { tellsTime && (isSeekableSource || (rewinding?.reach?.furthest ?? 0) >= RewindControls.least) }

    /// Puts a live stream that starts or goes on at its end. One the viewer went back in stays where they are.
    func catchUpWithLive() {
        guard source.isLive, !isBehind else { return }
        player.seekToLive()
    }

    /// Follows where in a live stream the picture is, for the controls.
    func bindRewind() -> [AnyCancellable] {
        guard let rewinding, case .live(let login) = source else {
            showRewind()
            return []
        }
        let moves = rewinding.rewindPublisher
            .merge(with: player.latencyPublisher.map { _ in () }, player.progressPublisher.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.showRewind() }
        let find = player.statePublisher
            .filter { $0 == .playing }
            .delay(for: .seconds(Self.findsRecordingAfter), scheduler: DispatchQueue.main)
            .sink { [weak rewinding] _ in rewinding?.findRecording(of: login) }
        return [AnyCancellable(moves), AnyCancellable(find)]
    }

    /// Where the picture is while it is back in the stream; nil while it is live.
    var pastPlace: PastPlace? {
        guard let rewinding, rewinding.isBehind, let moment = rewinding.moment, let reach = rewinding.reach else { return nil }
        return PastPlace(moment: moment, behind: reach.behind(at: moment), recording: rewinding.recording)
    }

    private func showRewind() {
        let wasBehind = overlay.isBehind
        defer {
            wasBehind == overlay.isBehind ? offerSkips() : updateNowPlaying()
            onRewind?()
        }
        guard let rewinding, !overlay.isShowingNotice, let reach = rewinding.reach else { return overlay.setRewind(nil) }
        let behind = rewinding.isBehind ? rewinding.moment.map(reach.behind) ?? overlay.rewind.display?.behind ?? 0 : nil
        overlay.setRewind(RewindDisplay(furthest: reach.furthest, behind: behind))
        if behind == nil, currentRate != 1 { applyRate(1) }
    }

    /// Goes to `moment` of the live stream, on its own clock, or to live when that is where it is.
    func goBack(to moment: Double) {
        guard let rewinding else { return }
        overlay.offerMissed(nil)
        pausedPart = nil
        listening?.pictureMoves()
        subtitles?.pictureMoved()
        rewinding.go(to: moment)
        MidgarSignals.noteFeature("rewind")
        if rewinding.isBehind, currentState != .paused { player.play() }
        showRewind()
    }

    /// Goes to `moment` of what the page plays: on the stream's own clock while it is live, the position in a past
    /// broadcast.
    func go(to moment: Double) {
        guard isSeekableSource else { return goBack(to: moment) }
        move(to: max(0, moment))
    }

    /// Whether the picture can be taken to `moment`.
    func reaches(_ moment: Double) -> Bool {
        isSeekableSource || rewinding?.reach?.oldest.map { moment >= $0 - 1 } == true
    }

    /// The newest moment of a live stream its viewer can have seen, whether the picture is there or back in the stream.
    var lastSeen: Double? { isBehind ? rewinding?.reach?.live : pictureTime }

    func goLive() {
        guard isBehind else { return }
        subtitles?.pictureMoved()
        rewinding?.goLive()
        listening?.pictureMoves()
        showRewind()
    }

    /// Moves a live picture by `seconds`. There is nothing ahead of live, so forward does nothing there.
    func skipLive(by seconds: TimeInterval) -> Bool {
        guard isSeekable, seconds < 0 || isBehind, let moment = rewinding?.moment else { return false }
        goBack(to: moment + seconds)
        return true
    }

    /// Remembers where a live picture was paused, and offers that part when the stream goes on at its end without it.
    func notePause(_ state: VideoState) {
        guard source.isLive, state == .paused || state == .playing else { return }
        if state == .paused {
            overlay.offerMissed(nil)
            guard pausedPart == nil, !isBehind, let moment = rewinding?.moment else { return }
            pausedPart = PausedPart(moment: moment, at: Date())
            return
        }
        guard let part = pausedPart else { return }
        pausedPart = nil
        let gone = Date().timeIntervalSince(part.at)
        guard !isBehind, gone >= Self.missedFrom, let stop = rewinding?.reach?.stop(at: part.moment, from: .live),
              stop.place != .live, abs(stop.moment - part.moment) < 2 else { return }
        missedMoment = part.moment
        overlay.offerMissed(gone, for: Self.missedStay)
    }
}

extension VideoViewController {
    func videoOverlay(_ overlay: VideoOverlayView, didSkipForward forward: Bool) {
        Haptics.impact(.light)
        skip(by: forward ? Self.skip : -Self.skip, flashes: false)
    }

    func videoOverlay(_ overlay: VideoOverlayView, didScrubBehind behind: Double) {
        Haptics.impact(.light)
        guard behind > 0, let live = rewinding?.reach?.live else { return goLive() }
        goBack(to: live - behind)
    }

    /// The words that were being said there, unless nobody spoke for a while.
    func videoOverlay(_ overlay: VideoOverlayView, lineBehind behind: Double) -> String? {
        guard let live = rewinding?.reach?.live, let line = listening?.listener.ledger.line(at: live - behind),
              live - behind - line.to < 4 else { return nil }
        return subtitles?.text(of: line)
    }

    func videoOverlayDidTapLive(_ overlay: VideoOverlayView) {
        Haptics.impact(.light)
        goLive()
        takeTurn()
        player.play()
    }

    func videoOverlayDidTapMissed(_ overlay: VideoOverlayView) {
        Haptics.impact(.light)
        guard let missedMoment else { return }
        self.missedMoment = nil
        goBack(to: missedMoment)
    }

    /// The farther jumps behind a long press on the skip, each only where the stream reaches that far.
    func videoOverlayRewindChoices(_ overlay: VideoOverlayView) -> [UIMenuElement] {
        guard let rewinding, let reach = rewinding.reach, let moment = rewinding.moment else { return [] }
        let jumps: [(String, TimeInterval)] = [
            (String(localized: "30 Seconds"), 30), (String(localized: "1 Minute"), 60), (String(localized: "5 Minutes"), 300), (String(localized: "30 Minutes"), 1800),
        ]
        var choices: [UIMenuElement] = jumps
            .filter { moment - $0.1 >= (reach.oldest ?? moment) }
            .map { title, seconds in
                UIAction(title: title, image: UIImage(systemName: "gobackward")) { [weak self] _ in self?.goBack(to: moment - seconds) }
            }
        if reach.isRecorded, let start = reach.oldest {
            choices.append(UIAction(title: String(localized: "Start of the Stream"), image: UIImage(systemName: "backward.end")) { [weak self] _ in
                self?.goBack(to: start)
            })
        }
        if let subtitles {
            choices.append(UIAction(title: SubtitleCopy.whatWasSaid, image: UIImage(systemName: "text.quote")) { [weak subtitles] _ in subtitles?.showList() })
        }
        return choices
    }
}
