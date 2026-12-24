import EmbrCore
import Foundation

/// Every word people read about subtitles.
enum SubtitleCopy {
    static let title = String(localized: "Subtitles")
    static let show = String(localized: "Show Subtitles", comment: "Playback menu")
    static let hide = String(localized: "Hide Subtitles", comment: "Playback menu")
    static let off = String(localized: "Off")
    static let asSpoken = String(localized: "As Spoken")
    static let moreLanguages = String(localized: "More Languages")
    static let streamerSpeaks = String(localized: "The Streamer Speaks")
    static let automatic = String(localized: "Automatic")
    static let chooseLanguage = String(localized: "Choose Language")
    static let waitForWords = String(localized: "Wait for Subtitles", comment: "Leaves Hyper Low Latency on this stream, so subtitles come in time")
    static let waitCost = String(localized: "Turns off Hyper Low Latency on this stream")
    static let wordsLate = String(localized: "Subtitles come late in Hyper. Wait for them", comment: "A button over the picture that leaves Hyper Low Latency on this stream, so subtitles come in time")
    static let whatWasSaid = String(localized: "What Was Said")
    static let listHint = String(localized: "Tap a line to go back to it")
    static let listNote = String(localized: "Embr writes this down on your device and forgets it when you leave the stream.")
    static let listAbout = String(localized: "Embr can write down what the streamer says, on your device, so you can read it and go back to any line.")
    static let listWaiting = String(localized: "Listening to the last two minutes")
    static let listQuiet = String(localized: "Nobody Has Said Anything Yet")
    static let listQuietHint = String(localized: "What the streamer says appears here as you hear it.")
    static let listJump = String(localized: "Show What Is Being Said")
    static let goBackHere = String(localized: "Go Back Here")
    static let copyLine = String(localized: "Copy")
    static let styleAndSize = String(localized: "Style and Size")
    static let sample = String(localized: "This is what subtitles look like.", comment: "A sample on the picture while the viewer chooses a look")
    static let mobileData = String(localized: "Use Mobile Data")
    static let mobileDataCost = String(localized: "About 72 MB an hour").holdingNumbers
    static let modelSize = String(localized: "Downloads about 150 MB once").holdingNumbers
    static let needsDownload = String(localized: "Needs a download once")

    static func fartherBehind(_ seconds: Int) -> String {
        String(localized: "Plays \(seconds) s farther behind live", comment: "Under Wait for Subtitles: what waiting for them costs")
    }

    static func twitchSays(_ language: String?) -> String {
        guard let language else { return String(localized: "Twitch doesn't say") }
        return String(localized: "Twitch says \(named(language))")
    }

    static func unsupported(_ language: String) -> String {
        String(localized: "Embr can't write down \(named(language)) yet")
    }

    static func untranslatable(from spoken: Locale, to target: Locale.Language) -> String {
        String(localized: "There is no translation from \(named(spoken.identifier)) to \(named(target.minimalIdentifier)) yet")
    }

    /// A choice as it stands in Settings.
    static func title(of choice: SubtitleChoice) -> String {
        switch choice {
        case .off: off
        case .asSpoken: asSpoken
        case .translated(let language): targetName(of: Locale.Language(identifier: language))
        }
    }

    /// A language in the viewer's own words, as it stands alone in a menu: "Spanish", "Espanja".
    static func name(of identifier: String) -> String { standingAlone(named(identifier)) }

    /// The same name inside a sentence, where most languages write it small: "espagnol", but "Spanisch".
    static func named(_ identifier: String) -> String {
        Locale.current.localizedString(forLanguageCode: SpokenLanguage.code(of: identifier)) ?? identifier
    }

    /// A language to translate into, with its region or script where that changes how it is written.
    static func targetName(of language: Locale.Language) -> String { standingAlone(targetNamed(language)) }

    /// The same name inside a sentence.
    static func targetNamed(_ language: Locale.Language) -> String {
        let code = language.languageCode?.identifier ?? language.minimalIdentifier
        let written = ["zh", "pt", "en", "es", "fr"].contains(code) ? Locale.current.localizedString(forIdentifier: language.minimalIdentifier) : nil
        return written ?? Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    private static func standingAlone(_ name: String) -> String {
        name.prefix(1).capitalized(with: .current) + name.dropFirst()
    }

    /// What the page says at the subtitles' place. `asked` is whether the viewer just chose something, so an answer they
    /// would not expect by itself is given only then.
    static func pill(for status: ListeningController.Status, asked: Bool) -> PlayerPill.Content? {
        switch status {
        case .off, .listening:
            return nil
        case .languageUnknown:
            return .init(text: String(localized: "Which language is this?"), symbol: "questionmark.bubble", isAction: true)
        case .unsupported(let language):
            return asked ? .init(text: unsupported(language), symbol: "captions.bubble", isAction: false) : nil
        case .untranslatable(let spoken, let target):
            return asked ? .init(text: untranslatable(from: spoken, to: target), symbol: "captions.bubble", isAction: false) : nil
        case .needsMobileData:
            return .init(text: String(localized: "Subtitles on mobile data, about 72 MB an hour").holdingNumbers, symbol: "antenna.radiowaves.left.and.right", isAction: true)
        case .needsTranslation(let spoken, let target):
            return .init(text: String(localized: "Get \(named(spoken.identifier)) to \(targetNamed(target))"), symbol: "arrow.down.circle", isAction: true)
        case .needsModel(let spoken):
            return .init(text: String(localized: "Get \(named(spoken.identifier)) subtitles, about 150 MB").holdingNumbers, symbol: "arrow.down.circle", isAction: true)
        case .downloading(let spoken, let share):
            return .init(text: String(localized: "Getting \(named(spoken.identifier))"), symbol: "arrow.down.circle", isAction: false, progress: share)
        case .unsure(let spoken):
            return .init(text: String(localized: "This doesn't sound like \(named(spoken.identifier))"), symbol: "questionmark.bubble", isAction: true)
        case .starting:
            return asked ? .init(text: String(localized: "Subtitles are on their way"), symbol: "captions.bubble", isAction: false) : nil
        case .failed:
            return .init(text: String(localized: "Subtitles stopped. Try again"), symbol: "arrow.clockwise", isAction: true)
        }
    }
}
