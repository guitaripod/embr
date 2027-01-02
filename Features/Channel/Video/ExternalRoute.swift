import Foundation

/// The screen a stream plays on while AirPlay, or a mirrored or wired display, has the picture instead of this device.
nonisolated struct ExternalRoute: Equatable, Sendable {
    let deviceName: String?

    /// The screen's name alone, for a line with an AirPlay symbol before it and no room for a sentence.
    var shortText: String {
        guard let deviceName, !deviceName.isEmpty else { return playingOnText }
        return deviceName
    }

    var playingOnText: String {
        guard let deviceName, !deviceName.isEmpty else { return String(localized: "Playing on another screen") }
        return String(localized: "Playing on \(deviceName)")
    }
}
