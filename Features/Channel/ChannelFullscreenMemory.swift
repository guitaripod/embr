import Foundation
import MidgarCore

/// The full-screen chat setup a viewer chose on one channel: the layout and the Overlay card's options, kept in the
/// raw form `Settings` stores them so a remembered setup and the defaults read alike.
nonisolated struct FullscreenSetup: Codable, Sendable, Equatable {
    var layout: String?
    var overlayOpacity: Double?
    var overlayComposer: Bool?
    var overlayHidden: Bool?
    var overlaySide: String?
    var overlayWidth: String?
    var overlayWidthPoints: Double?

    init(_ settings: Settings) {
        layout = settings.fullscreenChat
        overlayOpacity = settings.overlayChatOpacity
        overlayComposer = settings.overlayChatComposer
        overlayHidden = settings.overlayChatHidden
        overlaySide = settings.overlayChatSide
        overlayWidth = settings.overlayChatWidth
        overlayWidthPoints = settings.overlayChatWidthPoints
    }

    func apply(to settings: inout Settings) {
        settings.fullscreenChat = layout
        settings.overlayChatOpacity = overlayOpacity
        settings.overlayChatComposer = overlayComposer
        settings.overlayChatHidden = overlayHidden
        settings.overlayChatSide = overlaySide
        settings.overlayChatWidth = overlayWidth
        settings.overlayChatWidthPoints = overlayWidthPoints
    }

    /// The settings with this setup in place of their full-screen chat options.
    func applied(to settings: Settings) -> Settings {
        var result = settings
        apply(to: &result)
        return result
    }
}

/// Each channel's full-screen chat setup, the most recently changed first and at most `limit` of them, so a channel
/// opens full screen the way the viewer last left it there.
@MainActor
final class ChannelFullscreenMemory {
    static let shared = ChannelFullscreenMemory()
    static let limit = 200

    private nonisolated struct Entry: Codable, Sendable {
        let channelID: String
        let setup: FullscreenSetup
    }

    private let defaults: UserDefaults
    private let key: String
    private var entries: [Entry]

    init(defaults: UserDefaults = .standard, key: String = "channel.fullscreenSetups") {
        self.defaults = defaults
        self.key = key
        self.entries = Self.load(from: defaults, key: key)
    }

    var count: Int { entries.count }

    func setup(for channelID: String) -> FullscreenSetup? {
        entries.first { $0.channelID == channelID }?.setup
    }

    func remember(_ setup: FullscreenSetup, for channelID: String) {
        entries.removeAll { $0.channelID == channelID }
        entries.insert(Entry(channelID: channelID, setup: setup), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        persist()
    }

    func forget(_ channelID: String) {
        let before = entries.count
        entries.removeAll { $0.channelID == channelID }
        guard entries.count != before else { return }
        persist()
    }

    func forgetAll() {
        entries.removeAll()
        defaults.removeObject(forKey: key)
    }

    private func persist() {
        do {
            defaults.set(try JSONEncoder().encode(entries), forKey: key)
        } catch {
            MidgarLog.error("failed to persist full-screen setups: \(error)", category: .persistence)
        }
    }

    private static func load(from defaults: UserDefaults, key: String) -> [Entry] {
        guard let data = defaults.data(forKey: key) else { return [] }
        do {
            return try JSONDecoder().decode([Entry].self, from: data)
        } catch {
            MidgarLog.error("failed to decode full-screen setups, starting afresh: \(error)", category: .persistence)
            return []
        }
    }
}
