#if DEBUG
import Foundation

extension ListeningLanguages {
    /// What a device that can listen answers, for a capture that poses subtitles in a simulator, which has no speech
    /// engine: English and Japanese are there, the others wait to be downloaded.
    static let posed: [Locale]? = {
        guard ScreenshotRouter.option("Subtitles") != nil else { return nil }
        return ["de-DE", "en-US", "es-ES", "fr-FR", "hi-IN", "it-IT", "ja-JP", "ko-KR", "pt-BR", "zh-CN"].map(Locale.init(identifier:))
    }()

    nonisolated static let posedTargets = [
        "ar", "de", "en", "es", "fi", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant",
    ].map(Locale.Language.init(identifier:))

    nonisolated static func posedReadiness(of locale: Locale) -> Readiness {
        ["en", "ja"].contains(locale.language.languageCode?.identifier) ? .ready : .needsDownload
    }
}
#endif
