import Foundation

/// The words of a chat message worth translating: its plain text without emotes (Twitch's and the third-party ones
/// the catalog knows), mentions (tagged or typed as @name), links or cheers, with the spacing they leave behind collapsed. Nothing comes back for
/// a bot command or for too few letters to tell a language from, which keeps emote spam and "gg" off the translator.
public enum TranslatableText {
    public static let minimumLetters = 8

    public static func of(_ message: ChatMessage, catalog: EmoteCatalog) -> String? {
        guard message.moderation == .visible, !message.fragments.isEmpty else { return nil }
        let pieces = MessageTokenizer.tokens(for: message, catalog: catalog).compactMap { token -> String? in
            guard case .text(let value) = token else { return nil }
            return value
        }
        let text = pieces.joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .filter { !$0.hasPrefix("@") }
            .joined(separator: " ")
        guard !text.hasPrefix("!") else { return nil }
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= minimumLetters else { return nil }
        return text
    }
}
