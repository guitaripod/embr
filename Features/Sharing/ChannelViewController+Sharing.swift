import EmbrCore
import UIKit

extension ChannelViewController {
    /// The channel, or the moment on the picture for a viewer who went back in the stream to it.
    var pageToShare: SharePage {
        if pastChat?.isBack == true, let moment = videoController?.pictureTime, let page = pageToShare(at: moment) { return page }
        return .channel(id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName, artwork: shareArtwork)
    }

    /// The channel a chat message was written in, or the moment it was written while the list shows what was said back then.
    func pageToShare(with message: ChatMessage) -> SharePage? {
        pastChat?.isBack == true ? pageToShare(at: message.timestamp.timeIntervalSince1970) : nil
    }

    /// The stream at `moment`, where its streamer keeps recordings that everyone can watch.
    func pageToShare(at moment: Double) -> SharePage? {
        guard let rewinding = videoController?.rewinding, let recording = rewinding.recording, let start = rewinding.recordingStart else { return nil }
        let name = channel.broadcasterName.isEmpty ? channel.broadcasterLogin : channel.broadcasterName
        return .recording(
            recording, at: moment - start - SharePage.runUp, title: lastAppliedTitle ?? channel.title, artwork: shareArtwork,
            of: SharePage.Room(id: channel.id, login: channel.broadcasterLogin, name: name)
        )
    }

    func share(from button: UIView?) {
        Haptics.selection()
        ShareSheet.present(pageToShare, from: self, anchor: button)
    }
}
