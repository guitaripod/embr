import EmbrCore
import Foundation

/// Compares what a streamer says with what their chat wrote, off the main thread: a busy chat holds thousands of
/// messages at a time.
actor AnswerFinder {
    /// A chat message with the moment it was sent, on the stream's own clock.
    struct Sent: Sendable {
        let message: ChatMessage
        let at: Double
    }

    private struct Written {
        let id: String
        let text: String
        let at: Double
    }

    private var matcher: SpokenMatcher?
    private var language: String?
    /// The newest messages, for a language that becomes known, or changes, after they were written.
    private var recent: [Written] = []

    private static let memory = 50.0
    private static let recentLimit = 1500

    /// Notes messages that may be read aloud.
    func note(_ messages: [Sent], catalog: EmoteCatalog) {
        for sent in messages {
            guard let text = TranslatableText.of(sent.message, catalog: catalog) else { continue }
            recent.append(Written(id: sent.message.id, text: text, at: sent.at))
            matcher?.add(message: sent.message.id, text: text, at: sent.at)
        }
        guard let newest = recent.last else { return }
        recent.removeAll { $0.at < newest.at - Self.memory }
        if recent.count > Self.recentLimit { recent.removeFirst(recent.count - Self.recentLimit) }
    }

    /// Whether a message says enough to be recognised when it is read in `language`.
    func canRecognise(_ message: ChatMessage, catalog: EmoteCatalog, in language: String) -> Bool {
        guard let text = TranslatableText.of(message, catalog: catalog) else { return false }
        return SpokenMatcher(language: language).canRecognise(text)
    }

    /// Hears the next piece of speech and returns the messages it finishes reading.
    func hear(_ clause: SpokenClause, in language: String) -> [SpokenMatcher.Match] {
        if language != self.language {
            self.language = language
            var fresh = SpokenMatcher(language: language)
            for written in recent { fresh.add(message: written.id, text: written.text, at: written.at) }
            matcher = fresh
        }
        return matcher?.hear(clause.text, from: clause.from, to: clause.to) ?? []
    }
}
