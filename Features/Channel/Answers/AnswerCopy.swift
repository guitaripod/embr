import EmbrCore
import Foundation

/// Every word people read about messages the streamer reads aloud.
enum AnswerCopy {
    static let coming = String(localized: "Listen, your message is next")
    static let offerTitle = String(localized: "Know when you're heard")
    static let turnOn = String(localized: "Turn On")
    static let notNow = String(localized: "Not Now")
    static let ready = String(localized: "Ready. You'll feel a buzz just before it.")
    static let failed = String(localized: "The download stopped. Try again")

    static func reading(_ streamer: String) -> String {
        String(localized: "\(streamer) is reading your message")
    }

    static func offer(_ streamer: String) -> String {
        String(localized: "Embr can listen along on this device and buzz just before \(streamer) reads your message aloud.")
    }

    static func getting(_ language: String) -> String {
        String(localized: "Getting \(SubtitleCopy.named(language)), about 150 MB").holdingNumbers
    }
}
