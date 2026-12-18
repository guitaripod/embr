import UIKit
import SwiftUI
import NaturalLanguage
import Translation
import EmbrCore
import MidgarCore

/// Translates chat into the viewer's language on the device, through Apple's Translation models, so nothing a chatter
/// wrote leaves the phone. Telling a language apart is NaturalLanguage's, and only a confident guess that is not the
/// viewer's own language counts. Sessions are kept per source language for the life of the app; a pair whose
/// languages are not downloaded yet asks the system to download them once, from the message the viewer chose.
@MainActor
final class ChatTranslator {
    static let shared = ChatTranslator()

    enum Availability: Equatable {
        case ready
        case needsDownload
        case unsupported
    }

    enum Outcome: Equatable {
        case translated(String)
        case sameLanguage
        case needsDownload
        case unsupported
        case failed
    }

    static var isSupported: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    let target: Locale.Language
    private var sessions: [String: AnyObject] = [:]
    private var availabilities: [String: Availability] = [:]
    private var downloadHost: UIViewController?

    init(target: Locale.Language = ChatTranslator.viewerLanguage()) {
        self.target = target
    }

    /// The viewer's first preferred language, the one chat is translated into.
    nonisolated static func viewerLanguage() -> Locale.Language {
        Locale.Language(identifier: Locale.preferredLanguages.first ?? "en")
    }

    /// The language a piece of chat is written in, when NaturalLanguage is sure enough of it and it is not the one the
    /// viewer reads. Runs anywhere, so a busy chat can be sorted off the main thread.
    nonisolated static func foreignLanguage(of text: String, target: Locale.Language) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              language != .undetermined, confidence >= 0.8 else { return nil }
        let source = Locale.Language(identifier: language.rawValue)
        guard source.languageCode != target.languageCode else { return nil }
        return source
    }

    /// The name of a language in the viewer's own, for "Translate from Spanish".
    func name(of language: Locale.Language) -> String {
        let code = language.languageCode?.identifier ?? language.minimalIdentifier
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    func availability(from source: Locale.Language) async -> Availability {
        let key = source.minimalIdentifier
        if let known = availabilities[key], known != .needsDownload { return known }
        let status = await LanguageAvailability().status(from: source, to: target)
        let availability: Availability
        switch status {
        case .installed: availability = .ready
        case .supported: availability = .needsDownload
        default: availability = .unsupported
        }
        availabilities[key] = availability
        MidgarLog.info("chat translation \(key) -> \(target.minimalIdentifier): \(availability)", category: .chat)
        return availability
    }

    /// Translates text already known to be in `source`, only with languages on the device; nil when they are not or
    /// the translation failed.
    func translate(_ text: String, from source: Locale.Language) async -> String? {
        guard #available(iOS 26.0, *), await availability(from: source) == .ready else { return nil }
        nonisolated(unsafe) let session = session(for: source)
        do {
            let response = try await session.translate(text)
            let translated = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !translated.isEmpty, translated.caseInsensitiveCompare(text) != .orderedSame else { return nil }
            return translated
        } catch {
            MidgarLog.info("chat translation failed \(source.minimalIdentifier): \(error.localizedDescription)", category: .chat)
            return nil
        }
    }

    /// Translates one message the viewer asked for, asking the system to download the languages first when needed.
    func translate(_ text: String, presenter: UIViewController?) async -> Outcome {
        guard Self.isSupported else { return .unsupported }
        guard let source = Self.foreignLanguage(of: text, target: target) else { return .sameLanguage }
        switch await availability(from: source) {
        case .unsupported:
            return .unsupported
        case .needsDownload:
            guard let presenter, await requestDownload(from: source, presenter: presenter) else { return .needsDownload }
            availabilities[source.minimalIdentifier] = nil
        case .ready:
            break
        }
        guard let translated = await translate(text, from: source) else { return .failed }
        return .translated(translated)
    }

    @available(iOS 26.0, *)
    private func session(for source: Locale.Language) -> TranslationSession {
        let key = source.minimalIdentifier
        if let session = sessions[key] as? TranslationSession { return session }
        let session = TranslationSession(installedSource: source, target: target)
        sessions[key] = session
        return session
    }

    /// Shows the system's download sheet for the pair, through the one door Apple opens for it (a SwiftUI translation
    /// task), hosted invisibly over the page that asked; true once the languages are on the device.
    private func requestDownload(from source: Locale.Language, presenter: UIViewController) async -> Bool {
        guard downloadHost == nil else { return false }
        let configuration = TranslationSession.Configuration(source: source, target: target)
        return await withCheckedContinuation { continuation in
            let host = UIHostingController(rootView: TranslationDownloadPrompt(configuration: configuration) { [weak self] ready in
                self?.dismissDownloadHost()
                continuation.resume(returning: ready)
            })
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            host.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            presenter.addChild(host)
            presenter.view.addSubview(host.view)
            host.didMove(toParent: presenter)
            downloadHost = host
            MidgarLog.info("chat translation download asked \(source.minimalIdentifier)", category: .chat)
        }
    }

    private func dismissDownloadHost() {
        guard let host = downloadHost else { return }
        downloadHost = nil
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
    }
}

/// An empty view whose only job is the translation task that brings up the system's language download sheet.
private struct TranslationDownloadPrompt: View {
    let configuration: TranslationSession.Configuration
    let finished: @MainActor (Bool) -> Void

    var body: some View {
        Color.clear.translationTask(configuration) { session in
            nonisolated(unsafe) let session = session
            let ready: Bool
            do {
                try await session.prepareTranslation()
                ready = true
            } catch {
                ready = false
            }
            await finished(ready)
        }
    }
}
