import EmbrCore
import Foundation
import MidgarCore
import Translation

/// Puts what a streamer says into another language, clause by clause.
nonisolated protocol LineTranslating: AnyObject, Sendable {
    /// The clause in the other language, read as the continuation of the sentence it belongs to; nil when the
    /// translation failed.
    func translate(_ clause: String) async -> String?
    /// The next clause has nothing to do with the last one.
    func breakOff() async
}

/// Does it on the device, with Apple's models.
@available(iOS 26.0, *)
actor LineTranslator: LineTranslating {
    private let session: TranslationSession
    private var running: RunningTranslation

    init(from spoken: Locale.Language, to read: Locale.Language, joiner: String) {
        session = TranslationSession(installedSource: spoken, target: read)
        running = RunningTranslation(joiner: joiner)
    }

    func breakOff() {
        running.reset()
    }

    func translate(_ clause: String) async -> String? {
        do {
            let whole = try await translated(running.sentence(with: clause))
            let unseen = running.unseen(of: whole)
            running.add(clause, translation: whole)
            if let unseen, SpokenLanguage.isReadable(unseen) { return unseen }
            return try await translated(clause)
        } catch {
            running.reset()
            if Task.isCancelled { return nil }
            MidgarLog.info("listening: a line was not translated: \(error.localizedDescription)", category: .listening)
            return nil
        }
    }

    private func translated(_ text: String) async throws -> String {
        nonisolated(unsafe) let session = session
        return try await session.translate(text).targetText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
