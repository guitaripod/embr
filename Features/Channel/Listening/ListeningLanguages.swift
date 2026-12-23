import EmbrCore
import Foundation
import MidgarCore
import Speech
import Translation

/// Which languages this device can write down and translate, and the models for them. Apple keeps the models for every
/// app on the device, and lets one app hold five speech languages at a time, so the one used longest ago goes first.
@MainActor
final class ListeningLanguages {
    static let shared = ListeningLanguages()

    enum Readiness: Equatable {
        case ready
        case needsDownload
        case unsupported
    }

    private static let recentKey = "embr.listening.languages"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether this device can listen at all: iOS 26 on an iPhone 12 or newer, or an iPad with an A14 or M1.
    static var isSupported: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return SpeechTranscriber.isAvailable
    }

    /// Whether the app offers subtitles: where they can be written, and in a demo that only poses them.
    static var isOffered: Bool {
        #if DEBUG
        if ScreenshotRouter.option("Subtitles") != nil { return true }
        #endif
        return isSupported
    }

    /// The speech engine's own name for a language, or nil when it cannot write that language down.
    func speechLocale(for identifier: String) async -> Locale? {
        let wanted = Locale(identifier: identifier == "zh" && Self.readsTraditionalChinese ? "zh-TW" : identifier)
        #if DEBUG
        if let posed = Self.posed { return posed.first { $0.language.languageCode == wanted.language.languageCode } }
        #endif
        guard #available(iOS 26.0, *), Self.isSupported else { return nil }
        guard let match = await SpeechTranscriber.supportedLocale(equivalentTo: wanted),
              match.language.languageCode == wanted.language.languageCode else { return nil }
        return match
    }

    /// Whether the viewer reads Chinese in its traditional letters, which the engine writes for Taiwan only.
    private static var readsTraditionalChinese: Bool {
        Locale.preferredLanguages.map(Locale.Language.init(identifier:)).first { $0.languageCode == .chinese }?.script == .hanTraditional
    }

    /// Every language Apple translates into, one for each way of writing it.
    @concurrent nonisolated func translationTargets() async -> [Locale.Language] {
        #if DEBUG
        if await Self.posed != nil { return Self.posedTargets }
        #endif
        var seen = Set<String>()
        return await LanguageAvailability().supportedLanguages
            .sorted { $0.minimalIdentifier < $1.minimalIdentifier }
            .filter { seen.insert(($0.languageCode?.identifier ?? "") + ($0.script?.identifier ?? "")).inserted }
    }

    /// Every language the engine writes down, one locale for each.
    func spokenLanguages() async -> [Locale] {
        #if DEBUG
        if let posed = Self.posed { return posed }
        #endif
        guard #available(iOS 26.0, *), Self.isSupported else { return [] }
        var seen = Set<String>()
        return await SpeechTranscriber.supportedLocales
            .sorted { $0.identifier < $1.identifier }
            .filter { seen.insert($0.language.languageCode?.identifier ?? $0.identifier).inserted }
    }

    func speechReadiness(of locale: Locale) async -> Readiness {
        #if DEBUG
        if Self.posed != nil { return Self.posedReadiness(of: locale) }
        #endif
        guard #available(iOS 26.0, *), Self.isSupported else { return .unsupported }
        switch await AssetInventory.status(forModules: [SpeechReader.transcriber(for: locale)]) {
        case .installed: return .ready
        case .downloading: return .needsDownload
        case .supported: return Self.isAmong(await SpeechTranscriber.installedLocales, locale) ? .ready : .needsDownload
        default: return .unsupported
        }
    }

    /// Notes that `locale` is listened to, so its model is the last to be let go of. One that iOS or another app brought to
    /// the device, which Apple counts as missing from this one, is reserved for it as well.
    @available(iOS 26.0, *)
    func use(_ locale: Locale) async {
        noteUse(of: locale)
        guard !Self.isAmong(await AssetInventory.reservedLocales, locale) else { return }
        await makeRoom(for: locale)
        do {
            try await AssetInventory.reserve(locale: locale)
            MidgarLog.info("listening: \(locale.identifier) was on the device already", category: .listening)
        } catch {
            MidgarLog.info("listening: \(locale.identifier) could not be reserved: \(error.localizedDescription)", category: .listening)
        }
    }

    private static func isAmong(_ locales: [Locale], _ locale: Locale) -> Bool {
        let name = locale.identifier(.bcp47)
        return locales.contains { $0.identifier(.bcp47) == name }
    }

    func translationReadiness(from spoken: Locale, to read: Locale.Language) async -> Readiness {
        #if DEBUG
        if Self.posed != nil { return .ready }
        #endif
        switch await LanguageAvailability().status(from: spoken.language, to: read) {
        case .installed: return .ready
        case .supported: return .needsDownload
        default: return .unsupported
        }
    }

    /// Puts the speech model for `locale` on the device, telling `progress` how far the download is.
    @available(iOS 26.0, *)
    func prepare(_ locale: Locale, progress: @escaping @MainActor (Double) -> Void) async throws {
        let transcriber = SpeechReader.transcriber(for: locale)
        await makeRoom(for: locale)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
        MidgarLog.info("listening: downloading \(locale.identifier)", category: .listening)
        let watch = request.progress.publisher(for: \.fractionCompleted)
            .receive(on: DispatchQueue.main)
            .sink { fraction in MainActor.assumeIsolated { progress(fraction) } }
        defer { watch.cancel() }
        try await request.downloadAndInstall()
        MidgarLog.info("listening: \(locale.identifier) is on the device", category: .listening)
    }

    /// Lets go of the language used longest ago when this app already holds as many as Apple allows.
    @available(iOS 26.0, *)
    private func makeRoom(for locale: Locale) async {
        let held = await AssetInventory.reservedLocales
        guard held.count >= AssetInventory.maximumReservedLocales, !Self.isAmong(held, locale),
              let oldest = usedLongestAgo(of: held) else { return }
        await AssetInventory.release(reservedLocale: oldest)
        MidgarLog.info("listening: let go of \(oldest.identifier) for \(locale.identifier)", category: .listening)
    }

    /// The language of `held` that was listened to longest ago, one that never was before any other.
    func usedLongestAgo(of held: [Locale]) -> Locale? {
        let recent = recent
        return held.max { age(of: $0, in: recent) < age(of: $1, in: recent) }
    }

    /// How long ago a language was used, counted in languages used since.
    private func age(of locale: Locale, in recent: [String]) -> Int {
        recent.firstIndex(of: locale.identifier(.bcp47)) ?? recent.count
    }

    /// The languages that were listened to, the last one first.
    private var recent: [String] { defaults.stringArray(forKey: Self.recentKey) ?? [] }

    func noteUse(of locale: Locale) {
        let name = locale.identifier(.bcp47), recent = recent
        guard recent.first != name else { return }
        defaults.set(Array(([name] + recent.filter { $0 != name }).prefix(12)), forKey: Self.recentKey)
    }
}
