import AVFoundation
import EmbrCore
import UIKit

extension SubtitleController {
    /// How much larger than a film's the words are, since the picture is small.
    private static let floatingSize = 1.8

    /// Reads beforehand what the player's own captions need, once for each time it opens the stream, so they come on
    /// with the first look at the floating picture.
    func getReadyToFloat(from page: VideoViewController) {
        guard choice != .off, let player = page.player as? HLSVideoPlayer, player.offersCaptions,
              let item = player.currentItem, item !== readiedItem, item.status == .readyToPlay else { return }
        readiedItem = item
        Task { _ = await player.readyCaptions() }
    }

    /// Hands the words to the player while the picture floats over the Home Screen or another app. A locked phone shows
    /// no picture, so nobody reads them then.
    func followFloatingPicture(on page: VideoViewController) {
        guard choice != .off, let player = page.player as? HLSVideoPlayer, let captions = player.captions else {
            landFloatingPicture()
            return isSeen = false
        }
        let preferences = store.current.subtitlePreferences
        let writing = FloatingSubtitles.Writing(style: style, scale: preferences.textScale, wording: wording)
        if floating?.player !== player || floating?.writing != writing {
            endFloatingWords()
            floating = FloatingSubtitles(on: player, writing: writing)
        }
        guard let floating else { return isSeen = false }
        listening.isFloating = true
        let look = looks.look(for: page), size = Self.floatingSize * preferences.textScale
        captions.wear(look.hasStandardWords ? .init(size: size) : .init(look, size: size), onTop: preferences.atTop == true)
        isSeen = floating.canDraw && UIApplication.shared.isProtectedDataAvailable
        listening.readAhead = floating.readAhead(at: page.pictureTime)
        floating.follow(listening.listener.ledger, at: page.pictureTime, isHidden: page.adActive || !isSeen) { [self] in text(of: $0) }
    }

    func landFloatingPicture() {
        listening.isFloating = false
        endFloatingWords()
    }

    /// Takes the words off the floating picture. They are written on it again with the next look at it.
    func endFloatingWords() {
        guard let floating else { return }
        floating.end()
        self.floating = nil
        listening.readAhead = 0
    }
}
