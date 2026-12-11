import EmbrCore
import UIKit

extension ClipFeedViewController {
    /// Hands over how much of a clip was played as it leaves the screen, by a swipe or by the
    /// feed going away, and starts that clip's tally again for the next time it is on screen.
    func reportWatch(of clip: Clip) {
        let watch = watchTally.take(clip.id)
        onWatched?(clip, watch)
    }
}
