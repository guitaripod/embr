import EmbrCore
import Foundation
import MidgarCore
import Translation

/// Puts what a streamer says into the viewer's language, clause by clause, on the device.
@available(iOS 26.0, *)
actor LineTranslator {
    private let session: TranslationSession
    private var running: RunningTranslation

    init(from spoken: Locale.Language, to read: Locale.Language, joiner: String) {
        session = TranslationSession(installedSource: spoken, target: read)
        running = RunningTranslation(joiner: joiner)
    }

    /// The clause in the viewer's language, read as the continuation of the sentence it belongs to; nil when the
    /// translation failed.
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
