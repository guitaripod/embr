import Foundation
import Testing
@testable import EmbrCore

@Suite struct TranslatableTextTests {
    private static let kekw = Emote(id: "1", name: "KEKW", provider: .betterTTV, images: EmoteImageSet(urlsByScale: [:]))
    private static let catalog = EmoteCatalog(channel: ["KEKW": kekw])

    private static func message(_ fragments: [ChatFragment], moderation: ModerationState = .visible) -> ChatMessage {
        ChatMessage(
            id: UUID().uuidString,
            channelID: "c",
            timestamp: Date(),
            author: ChatUser(id: "u", login: "u", displayName: "u"),
            fragments: fragments,
            moderation: moderation
        )
    }

    @Test func keepsWordsAndDropsEmotesAndMentions() {
        let message = Self.message([
            .mention(MentionRef(userID: "2", login: "pepe", displayName: "Pepe")),
            .text(" qué buena jugada KEKW  hermano "),
            .emote(TwitchEmoteRef(id: "25", text: "Kappa")),
        ])
        #expect(TranslatableText.of(message, catalog: Self.catalog) == "qué buena jugada hermano")
    }

    @Test func dropsTypedMentions() {
        let message = Self.message([.text("@maskeiko01 Sim, está no começo do titulo.")])
        #expect(TranslatableText.of(message, catalog: Self.catalog) == "Sim, está no começo do titulo.")
    }

    @Test func dropsLinks() {
        let message = Self.message([.text("mira esto https://example.com/clip ahora mismo")])
        #expect(TranslatableText.of(message, catalog: Self.catalog) == "mira esto ahora mismo")
    }

    @Test func emoteSpamHasNothingToTranslate() {
        let message = Self.message([.text("KEKW KEKW KEKW KEKW"), .emote(TwitchEmoteRef(id: "25", text: "Kappa"))])
        #expect(TranslatableText.of(message, catalog: Self.catalog) == nil)
    }

    @Test func tooFewLettersToTellALanguage() {
        #expect(TranslatableText.of(Self.message([.text("gg wp")]), catalog: Self.catalog) == nil)
        #expect(TranslatableText.of(Self.message([.text("1234567890 !!")]), catalog: Self.catalog) == nil)
    }

    @Test func commandsAndRemovedMessagesAreSkipped() {
        #expect(TranslatableText.of(Self.message([.text("!uptime por favor amigos")]), catalog: Self.catalog) == nil)
        #expect(TranslatableText.of(Self.message([.text("esto fue borrado ya")], moderation: .deleted), catalog: Self.catalog) == nil)
    }
}
