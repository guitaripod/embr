import Foundation

extension ChatMessage {
    /// The message with its writer's color lightened on a dark page or darkened on a light one until the name reads. Twitch
    /// lets a name be pure blue, which a picture on black would lose, and a picture has no setting to turn.
    public nonisolated func legible(on page: ChatStyle.Ink) -> ChatMessage {
        guard let color = author.color else { return self }
        let ink = ChatStyle.Ink(color).readable(on: page, contrast: 5)
        var message = self
        message.author = ChatUser(id: author.id, login: author.login, displayName: author.displayName, color: ink.chatColor)
        return message
    }
}

extension ChatStyle.Ink {
    fileprivate nonisolated var chatColor: ChatColor {
        ChatColor(red: UInt8(truncatingIfNeeded: rgb >> 16), green: UInt8(truncatingIfNeeded: rgb >> 8), blue: UInt8(truncatingIfNeeded: rgb))
    }
}
