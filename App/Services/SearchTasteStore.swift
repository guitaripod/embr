import Foundation
import EmbrCore

/// What Search learns on this device: the categories the viewer watches (``CategoryTaste``) and how Twitch's top
/// categories stood over the last days (``CategoryRankHistory``). Neither leaves the device; clearing Recently Watched,
/// signing out or erasing the app's data clears the taste.
@MainActor
final class SearchTasteStore {
    static let shared = SearchTasteStore()

    private(set) var taste: CategoryTaste
    private(set) var rankHistory: CategoryRankHistory

    private let defaults: UserDefaults
    private static let tasteKey = "search.taste"
    private static let rankKey = "search.rankHistory"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        taste = Self.load(CategoryTaste.self, key: Self.tasteKey, from: defaults) ?? CategoryTaste()
        rankHistory = Self.load(CategoryRankHistory.self, key: Self.rankKey, from: defaults) ?? CategoryRankHistory()
    }

    /// A channel page reached a live stream in this category.
    func noteVisit(gameID: String, name: String) {
        note(gameID: gameID, name: name, weight: CategoryTaste.visitWeight)
    }

    /// The viewer stayed on a live stream in this category long enough to count it as watched.
    func noteWatched(gameID: String, name: String) {
        note(gameID: gameID, name: name, weight: CategoryTaste.watchWeight)
    }

    func learnArt(_ categories: [GameCategory]) {
        let before = taste
        taste.learnArt(categories)
        if taste != before { persist(taste, key: Self.tasteKey) }
    }

    func forget(gameID: String) {
        taste.mute(id: gameID)
        persist(taste, key: Self.tasteKey)
    }

    func recordTop(_ top: [GameCategory]) {
        let before = rankHistory
        rankHistory.record(top)
        if rankHistory != before { persist(rankHistory, key: Self.rankKey) }
    }

    func clearTaste() {
        taste = CategoryTaste()
        defaults.removeObject(forKey: Self.tasteKey)
    }

    func reset() {
        clearTaste()
        rankHistory = CategoryRankHistory()
        defaults.removeObject(forKey: Self.rankKey)
    }

    #if DEBUG
    /// Poses a taste for screenshots without writing over the device's own.
    func seedForScreenshots(_ seeded: CategoryTaste, history: CategoryRankHistory) {
        taste = seeded
        rankHistory = history
    }
    #endif

    private func note(gameID: String, name: String, weight: Double) {
        taste.note(id: gameID, name: name, weight: weight)
        persist(taste, key: Self.tasteKey)
    }

    private func persist<Value: Encodable>(_ value: Value, key: String) {
        #if DEBUG
        if DemoWorld.isActive { return }
        #endif
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    private static func load<Value: Decodable>(_ type: Value.Type, key: String, from defaults: UserDefaults) -> Value? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
