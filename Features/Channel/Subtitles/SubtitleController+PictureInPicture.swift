import AVFoundation
import EmbrCore
import UIKit

extension SubtitleController {
    /// How much larger than a film's the words are, since the picture is small.
    private static let floatingSize = 1.8
    /// How high the words are for a picture Embr draws itself, as a share of its height.
    private static let floatingShare = 0.092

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
        if let picture = (page.player as? HLSVideoPlayer)?.floating, picture.isRunning { return drawWithChat(on: picture, of: page) }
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

    /// Where the window shows a picture Embr draws itself, the words go into it as they go onto the page, at the moment they
    /// are said.
    private func drawWithChat(on picture: FloatingPicture, of page: VideoViewController) {
        landFloatingPicture()
        isSeen = choice != .off && UIApplication.shared.isProtectedDataAvailable
        guard isSeen, !page.adActive, let time = page.pictureTime, let size = picture.pictureSize else { return picture.write(nil, onTop: false) }
        let preferences = store.current.subtitlePreferences
        let points = min(max(size.height * Self.floatingShare, 9), 30) * preferences.textScale * style.size
        picture.write(painter(at: time, points: points, width: size.width - points, rowLimit: 2), onTop: preferences.atTop == true)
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
