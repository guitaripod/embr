import EmbrCore
import UIKit

/// Something in Embr that has a page at embr.midgarcorp.cc: its link, the words and picture its share sheet leads with, and
/// the channel it belongs to, whose emotes a chat message sent along can use.
struct SharePage {
    struct Room {
        let id: String
        let login: String
        let name: String
    }

    let link: SharedLink
    let title: String
    var artwork: URL?
    var room: Room?

    static func channel(id: String, login: String, name: String, artwork: URL? = nil) -> SharePage {
        let shown = name.isEmpty ? login : name
        return SharePage(link: .channel(login.lowercased()), title: shown, artwork: artwork, room: Room(id: id, login: login, name: shown))
    }

    static func clip(_ clip: Clip) -> SharePage {
        SharePage(
            link: clip.url.flatMap { SharedLink($0) } ?? .clip(slug: clip.id, login: nil),
            title: clip.title.isEmpty ? clip.broadcasterName : clip.title,
            artwork: clip.thumbnailURL,
            room: Room(id: clip.broadcasterID, login: clip.broadcasterName.lowercased(), name: clip.broadcasterName))
    }

    /// A past broadcast, at a moment of it when the viewer is somewhere inside.
    static func video(_ video: VideoOnDemand, at position: TimeInterval? = nil) -> SharePage {
        let moment = position.map { Int($0) }.flatMap { $0 >= 5 ? $0 : nil }
        return SharePage(
            link: .video(id: video.id, at: moment),
            title: video.title.isEmpty ? video.userName : video.title,
            artwork: MediaRowCell.thumbnailURL(video.thumbnailURLTemplate, width: 640, height: 360),
            room: Room(id: video.userID, login: video.userLogin, name: video.userName))
    }

    static func category(slug: String, name: String, artwork: URL?) -> SharePage {
        SharePage(link: .category(slug), title: name, artwork: artwork)
    }

    /// The emotes a line on this page is drawn with: its channel's, or the ones every channel has.
    @MainActor
    func emotes() async -> EmoteCatalog {
        guard let room else { return await AppContainer.shared.emotes.loadGlobal().emotes }
        return await AppContainer.shared.emotes.loadChannel(broadcasterID: room.id, login: room.login).emotes
    }
}
