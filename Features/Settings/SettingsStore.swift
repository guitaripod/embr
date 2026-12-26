import Foundation
import Combine
import EmbrCore
import MidgarCore

@MainActor
final class SettingsStore {
    static let shared = SettingsStore()

    let changes = PassthroughSubject<Settings, Never>()

    private(set) var current: Settings

    private let defaults: UserDefaults
    private let key = "settings"
    private var pendingWrite: DispatchWorkItem?
    private let writeDelay: TimeInterval = 0.5

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.current = Self.load(from: defaults, key: "settings")
        takeOverFold()
    }

    /// Until the floating player had settings of its own, the size it was left at stood by itself.
    private func takeOverFold() {
        let key = "floatingPlayer.folded"
        guard defaults.object(forKey: key) != nil else { return }
        let folded = defaults.bool(forKey: key)
        if folded, current.floatingPlayer == nil { current.leavingStream = .small }
        defaults.removeObject(forKey: key)
        if folded { persist(current) }
    }

    func update(_ mutate: (inout Settings) -> Void) {
        var next = current
        mutate(&next)
        guard next != current else { return }
        current = next
        changes.send(next)
        schedulePersist(next)
    }

    /// Tells every observer to read the settings again, for a change that lives outside them: a Founding Supporter's
    /// looks turning on or off.
    func republish() {
        changes.send(current)
    }

    func reset() {
        pendingWrite?.cancel()
        pendingWrite = nil
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: "\(key).backup")
        current = .default
        changes.send(current)
    }

    func flush() {
        pendingWrite?.cancel()
        pendingWrite = nil
        persist(current)
    }

    private func schedulePersist(_ settings: Settings) {
        pendingWrite?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.persist(settings)
        }
        pendingWrite = work
        DispatchQueue.main.asyncAfter(deadline: .now() + writeDelay, execute: work)
    }

    private func persist(_ settings: Settings) {
        do {
            let data = try JSONEncoder().encode(settings)
            defaults.set(data, forKey: key)
        } catch {
            MidgarLog.error("failed to persist settings: \(error)", category: .persistence)
        }
    }

    private static func load(from defaults: UserDefaults, key: String) -> Settings {
        guard let data = defaults.data(forKey: key) else { return .default }
        do {
            return try JSONDecoder().decode(Settings.self, from: data)
        } catch {
            MidgarLog.error("failed to decode settings, preserving raw blob under \(key).backup: \(error)", category: .persistence)
            defaults.set(data, forKey: "\(key).backup")
            return .default
        }
    }
}
