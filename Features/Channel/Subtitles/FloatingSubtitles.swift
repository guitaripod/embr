import AVFoundation
import EmbrCore
import MidgarCore
import UIKit

/// Writes one player's subtitles for picture in picture, where nothing of the page is on screen and only the player can
/// draw. It decides what stands on the picture as the page does, a few seconds before the picture gets there, because
/// that is when the player takes it.
///
/// The picture comes first. A stream that stalls with captions on may never go on, so they step aside as soon as the
/// picture waits for data, during an ad, while nobody can see it and when the player opens the stream anew, and come
/// back once the picture has moved for a while. After three stalls soon after they came on they stay away.
@MainActor
final class FloatingSubtitles {
    private enum Drawing {
        case aside
        case readying
        case ready
        case on
    }

    /// What the words depend on once they are written. Another one takes a track of its own, since what the player was
    /// given stays as it is.
    struct Writing: Equatable {
        let style: SubtitleStyle
        let scale: Double
        let wording: SubtitleController.Wording
    }

    /// How wide a row may be, in type sizes: about thirty letters, which fill the picture at the size they are drawn at.
    private static let rowWidth: CGFloat = 15.5
    private static let rows = 2
    private static let step = 0.1
    private static let settled = 2.0
    private static let patience = 2.5
    /// A stall this soon after captions were turned on counts against them.
    private static let probation = 60.0
    private static let mostTroubles = 3
    /// Nothing is written for what the picture is past by more than this.
    private static let past = 1.0

    private(set) weak var player: HLSVideoPlayer?
    let writing: Writing
    private let feed: CaptionFeed
    private let typesetter: SubtitleTypesetter
    private var stage = SubtitleStage()
    private var drawing = Drawing.aside
    private weak var item: AVPlayerItem?
    private var onSince = 0.0
    private var movesSince: Double?
    private var standsSince: Double?
    private var troubles = 0

    /// Nil for a player that has no place for captions.
    init?(on player: HLSVideoPlayer, writing: Writing) {
        guard let feed = player.captions else { return nil }
        self.player = player
        self.writing = writing
        self.feed = feed
        let font = writing.style.font(of: 20)
        typesetter = SubtitleTypesetter(width: Self.rowWidth * 20 / writing.scale, rows: Self.rows) { ($0 as NSString).size(withAttributes: [.font: font]).width }
        if player.avPlayer.timeControlStatus == .playing { movesSince = CaptionFeed.now - Self.settled }
    }

    var isOn: Bool { drawing == .on }

    /// How many seconds before the picture gets to them words have to be there now. What the player was given stays as it
    /// is, so that is more than the track's own lead for as long as it runs farther ahead: just after the captions came on
    /// and after the picture stood.
    func readAhead(at picture: Double?) -> Double {
        guard isOn else { return 0 }
        guard let picture, let written = feed.written else { return CaptionTrack.lead }
        return max(CaptionTrack.lead, written - picture)
    }

    /// Whether words written now can come onto the picture sooner or later.
    var canDraw: Bool { player?.offersCaptions == true && troubles < Self.mostTroubles }

    /// Writes on for a picture at `picture`, nil while the player cannot say, and turns the captions on or off. They
    /// step aside while `isHidden`.
    func follow(_ ledger: SpokenLedger, at picture: Double?, isHidden: Bool, text: (SpokenLine) -> String) {
        guard let player else { return }
        let now = CaptionFeed.now, status = player.avPlayer.timeControlStatus
        movesSince = status == .playing ? movesSince ?? now : nil
        standsSince = status == .playing ? nil : standsSince ?? now
        switch drawing {
        case .aside:
            guard !isHidden, canDraw, let movesSince, now - movesSince >= Self.settled else { return }
            getReady(player)
        case .readying:
            return
        case .ready:
            guard !isHidden, canDraw, let picture, let item = player.currentItem else { return drawing = .aside }
            turnOn(for: item, of: player, at: picture)
            write(ledger, at: picture, isMoving: status == .playing, text: text)
        case .on:
            if isHidden || !canDraw || item !== player.currentItem { return stepAside("nothing to draw on") }
            if let picture, !feed.covers(picture) { return stepAside("the picture went back before them") }
            if let standsSince, now - standsSince > Self.patience, status != .paused || UIApplication.shared.applicationState == .background {
                if status != .paused, now - onSince < Self.probation { troubles += 1 }
                return stepAside("the picture stands")
            }
            write(ledger, at: picture, isMoving: status == .playing, text: text)
        }
    }

    func end() {
        guard drawing != .aside else { return }
        stepAside("the picture landed")
    }

    private func getReady(_ player: HLSVideoPlayer) {
        drawing = .readying
        Task { [weak self] in
            let isReady = await player.readyCaptions()
            guard let self, self.drawing == .readying else { return }
            self.drawing = isReady ? .ready : .aside
            if !isReady { self.movesSince = CaptionFeed.now }
        }
    }

    private func turnOn(for item: AVPlayerItem, of player: HLSVideoPlayer, at picture: Double) {
        feed.begin(around: picture, loaded: player.secondsLoaded)
        feed.write("", until: picture - Self.past)
        drawing = .on
        (self.item, onSince) = (item, CaptionFeed.now)
        MidgarLog.info("captions on in picture in picture", category: .playback)
        Task { [weak self] in
            guard await !player.drawCaptions(true, on: item), let self, self.item === item else { return }
            self.troubles += 1
            self.stepAside("the stream has no place for them")
        }
    }

    private func stepAside(_ reason: String) {
        MidgarLog.info("captions aside: \(reason)\(troubles > 0 ? ", \(troubles) stalls so far" : "")", category: .playback)
        let item = item
        drawing = .aside
        movesSince = nil
        self.item = nil
        Task { [feed, weak player, weak self] in
            if let item { _ = await player?.drawCaptions(false, on: item) }
            if self?.isOn != true { feed.end() }
        }
    }

    private func write(_ ledger: SpokenLedger, at picture: Double?, isMoving: Bool, text: (SpokenLine) -> String) {
        guard let (from, to) = feed.goal(for: picture, isMoving: isMoving) else { return }
        var written = max(from, (picture ?? to - CaptionTrack.lead) - Self.past)
        if written > from { feed.write("", until: written) }
        while written < to {
            let moment = min(written + Self.step, to)
            let blocks = stage.blocks(of: ledger, at: moment, setting: typesetter, rowLimit: Self.rows, writing: text)
            feed.write(blocks.flatMap(\.rows).joined(separator: "\n"), until: moment)
            written = moment
        }
    }
}
