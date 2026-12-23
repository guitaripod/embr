import EmbrCore
import Foundation
import os

/// What stands on the picture, handed from the page that writes it down to the loader that gives it to the player, which
/// asks for it about once a second on a queue of its own. It goes on by itself while the page is busy, since a list that
/// stands still would stop the picture.
nonisolated final class CaptionFeed: Sendable {
    private struct Page {
        var track: CaptionTrack?
        var dress: CaptionTrack.Dress?
        var isOnTop = false
    }

    private let page = OSAllocatedUnfairLock(initialState: Page())

    private static let start = ContinuousClock.now
    /// Seconds on a clock that runs on while the device sleeps.
    static var now: Double { (ContinuousClock.now - start) / .seconds(1) }

    /// The moment up to which something is written, nil while nothing is.
    var written: Double? { page.withLock { $0.track?.written } }

    func begin(around picture: Double, loaded: Double) {
        page.withLock { $0.track = CaptionTrack(around: picture, loaded: loaded, at: Self.now) }
    }

    /// How the words look from the next piece on.
    func wear(_ dress: CaptionTrack.Dress, onTop: Bool) {
        page.withLock { ($0.dress, $0.isOnTop) = (dress, onTop) }
    }

    func covers(_ picture: Double) -> Bool {
        page.withLock { $0.track?.covers(picture) == true }
    }

    /// Where the page has to write to now, from what is written on.
    func goal(for picture: Double?, isMoving: Bool) -> (from: Double, to: Double)? {
        page.withLock { page in
            guard let goal = page.track?.goal(for: picture, isMoving: isMoving, at: Self.now), let written = page.track?.written else { return nil }
            return (written, goal)
        }
    }

    func write(_ text: String, until moment: Double) {
        page.withLock { $0.track?.write(text, until: moment) }
    }

    func end() {
        page.withLock { $0.track = nil }
    }

    func playlist(tiedTo tie: CaptionTrack.Tie) -> String {
        page.withLock { page in
            page.track?.keepUp(at: Self.now)
            return page.track?.playlist(tiedTo: tie, onTop: page.isOnTop, dress: page.dress) ?? CaptionTrack.nothing
        }
    }
}
