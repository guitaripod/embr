import Intents
import UIKit
import UserNotifications
import EmbrCore
import MidgarCore

/// The person a notification is about: their picture on it, and one stack in Notification Center for every live alert.
/// Where Embr is signed for communication notifications their picture stands where the app's icon was, with the icon as
/// its badge. Elsewhere it is the small picture at the notification's edge.
@MainActor
struct NoticeAvatar {
    /// The thread every live alert, crowd and reminder shares, which is what makes iOS stack them.
    static let liveThread = "live"
    private static let side: CGFloat = 100
    private static let scale: CGFloat = 3

    /// Whether the build may show a sender's picture in place of its icon: the activity type is declared in
    /// `project.yml` together with the communication entitlement, never without it.
    static let showsSenders = (Bundle.main.object(forInfoDictionaryKey: "NSUserActivityTypes") as? [String])?
        .contains("INSendMessageIntent") == true

    /// The pictures of these channels, by id, looked up in one request; a channel whose picture fails is left out.
    static func pictures(of channelIDs: [String], api: TwitchAPIProviding) async -> [String: UIImage] {
        let ids = Array(Set(channelIDs))
        guard !ids.isEmpty else { return [:] }
        do {
            var urls: [(String, URL)] = []
            for start in stride(from: 0, to: ids.count, by: 100) {
                let users = try await api.users(ids: Array(ids[start..<min(start + 100, ids.count)]))
                urls += users.compactMap { user in user.profileImageURL.map { (user.id, $0) } }
            }
            return await withTaskGroup(of: (String, UIImage?).self) { group in
                for (id, url) in urls {
                    group.addTask { (id, await ImageLoader.shared.avatarImage(for: url, side: side, scale: scale)) }
                }
                var found: [String: UIImage] = [:]
                for await (id, image) in group { found[id] = image }
                return found
            }
        } catch {
            MidgarLog.debug("notification avatars skipped: \(error)", category: .app)
            return [:]
        }
    }

    /// The finished notification: `content` with the channel's picture on it, and the stream's picture when there is one.
    static func dress(_ content: UNMutableNotificationContent, senderID: String, avatar: UIImage?, stream: UIImage?) -> UNNotificationContent {
        guard showsSenders, let avatar else {
            content.attachments = [avatar, stream].compactMap(attachment)
            return content
        }
        content.attachments = [stream].compactMap(attachment)
        return sent(content, by: senderID, avatar: avatar)
    }

    /// The faces of a crowd as one picture, at most four of them.
    static func crowd(_ faces: [UIImage]) -> UIImage? {
        let shown = Array(faces.prefix(4))
        guard shown.count > 1 else { return shown.first }
        let size = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: size, format: format(scale)).image { _ in
            for (face, cell) in zip(shown, crowdCells(shown.count, in: size)) { fill(face, in: cell) }
        }
    }

    /// Where each face of a crowd goes: halves for two, one half and two quarters for three, quarters for four.
    static func crowdCells(_ count: Int, in size: CGSize) -> [CGRect] {
        let width = size.width / 2, height = size.height / 2
        let left = CGRect(x: 0, y: 0, width: width, height: size.height)
        let topRight = CGRect(x: width, y: 0, width: width, height: height)
        let bottomRight = CGRect(x: width, y: height, width: width, height: height)
        switch count {
        case ...1: return [CGRect(origin: .zero, size: size)]
        case 2: return [left, left.offsetBy(dx: width, dy: 0)]
        case 3: return [left, topRight, bottomRight]
        default: return [CGRect(x: 0, y: 0, width: width, height: height), topRight, CGRect(x: 0, y: height, width: width, height: height), bottomRight]
        }
    }

    /// `content` as a message from the channel. The title is the sender's name and the subtitle the conversation's,
    /// which iOS shows only for a group, so the viewer stands in as its second member. Nothing is donated: a channel
    /// going live is no suggestion for the share sheet.
    private static func sent(_ content: UNMutableNotificationContent, by senderID: String, avatar: UIImage) -> UNNotificationContent {
        guard let data = avatar.pngData() else { return content }
        let sender = person(senderID, name: content.title, image: INImage(imageData: data))
        let viewer = person("viewer", name: "", image: nil)
        let intent = INSendMessageIntent(
            recipients: content.subtitle.isEmpty ? nil : [sender, viewer],
            outgoingMessageType: .outgoingMessageText,
            content: content.body,
            speakableGroupName: content.subtitle.isEmpty ? nil : INSpeakableString(spokenPhrase: content.subtitle),
            conversationIdentifier: "channel.\(senderID)",
            serviceName: nil,
            sender: sender,
            attachments: nil
        )
        intent.setImage(sender.image, forParameterNamed: \.sender)
        if !content.subtitle.isEmpty { intent.setImage(sender.image, forParameterNamed: \.speakableGroupName) }
        do {
            guard let dressed = try content.updating(from: intent).mutableCopy() as? UNMutableNotificationContent else { return content }
            dressed.threadIdentifier = content.threadIdentifier
            return dressed
        } catch {
            MidgarLog.notice("notification keeps the app's icon: \(error)", category: .app)
            return content
        }
    }

    private static func person(_ id: String, name: String, image: INImage?) -> INPerson {
        INPerson(personHandle: INPersonHandle(value: id, type: .unknown), nameComponents: nil, displayName: name, image: image, contactIdentifier: nil, customIdentifier: id)
    }

    /// iOS shows the first picture of a notification small at its edge and large when it is pressed.
    private static func attachment(_ image: UIImage?) -> UNNotificationAttachment? {
        guard let data = image?.jpegData(compressionQuality: 0.88) else { return nil }
        let name = UUID().uuidString
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("notice-\(name).jpg")
        do {
            try data.write(to: file)
            return try UNNotificationAttachment(identifier: name, url: file, options: [UNNotificationAttachmentOptionsTypeHintKey: "public.jpeg"])
        } catch {
            try? FileManager.default.removeItem(at: file)
            MidgarLog.debug("notification picture skipped: \(error)", category: .app)
            return nil
        }
    }

    private static func format(_ scale: CGFloat) -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return format
    }

    /// Draws `image` over the whole of `rect`, cropping what does not fit.
    private static func fill(_ image: UIImage, in rect: CGRect) {
        guard image.size.width > 0, image.size.height > 0, let context = UIGraphicsGetCurrentContext() else { return }
        let ratio = max(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        context.saveGState()
        context.clip(to: rect)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }
}
