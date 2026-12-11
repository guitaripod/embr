import EmbrCore
import MidgarCore
import UIKit

/// A fresh look-up of a clip's video when the signed link behind it has gone stale, before the page
/// calls the clip broken.
extension ClipFeedViewController {
    /// A clip whose player failed is looked up again once before its error shows: the worker's signed
    /// link expires, and a stale link is not a broken clip. The demo world has no clip video at all, so
    /// its pages keep their invented frame rather than an error a capture would show.
    func recoverOnce(_ clipID: String) -> Bool {
        #if DEBUG
        if DemoWorld.isActive {
            cell(for: clipID)?.setBuffering(false)
            return true
        }
        #endif
        guard !recoveredClipIDs.contains(clipID), let clip = clips.first(where: { $0.id == clipID }) else { return false }
        recoveredClipIDs.insert(clipID)
        MidgarLog.notice("clip \(clipID) failed, looking it up again", category: .playback)
        reload(clip)
        return true
    }

    /// Forgets the clip's video address and its player, then prepares it again, playing it if it is the
    /// clip on screen.
    func reload(_ clip: Clip) {
        Task { [weak self] in
            guard let self else { return }
            await self.sources.forget(clip.id)
            let keep = self.clips.indices.contains(self.currentIndex) ? self.neighbourhood(of: self.currentIndex) : []
            self.players.keep(only: Set(keep.map(\.id)).subtracting([clip.id]))
            self.cell(for: clip.id)?.attach(nil)
            await self.preparePlayer(for: clip, makeActive: self.currentClip?.id == clip.id)
        }
    }
}
