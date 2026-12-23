import EmbrCore
import UIKit

extension ChannelViewController {
    var pageToShare: SharePage {
        .channel(id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName, artwork: shareArtwork)
    }

    func share(from button: UIView?) {
        Haptics.selection()
        ShareSheet.present(pageToShare, from: self, anchor: button)
    }
}
