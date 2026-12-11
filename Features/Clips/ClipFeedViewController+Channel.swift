import EmbrCore
import MidgarCore
import UIKit

/// The way from a clip page to its channel, which the room's follow list knows and a channel's own feed does not need.
extension ClipFeedViewController {
    func clipCell(_ cell: ClipFeedCell, didOpenChannel link: ClipChannelLink) {
        guard let onOpenChannel else { return }
        MidgarLog.info("clip feed opens channel \(link.login), live \(link.isLive)", category: .playback)
        onOpenChannel(link)
    }

    /// Links the pages on screen to their channels again, after the follow list arrived or who is live changed.
    func refreshChannelLinks() {
        guard isViewLoaded, let channelLink else { return }
        for case let cell as ClipFeedCell in collectionView.visibleCells {
            guard let clip = cell.clip else { continue }
            cell.setChannelLink(channelLink(clip))
        }
    }
}
