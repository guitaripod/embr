import EmbrCore
import Foundation

/// What each TV is given to play live streams from. One that did not get on with something is given the next thing at once
/// for as long as the app runs, and from the start once that has happened in two runs; the next build of Embr tries anew.
@MainActor
final class TVSupplyBook {
    static let shared = TVSupplyBook()

    private nonisolated struct Entry: Codable {
        var build: String
        var supply: Int
        var times: Int
    }

    private static let key = "embr.tvSupply"
    private static let times = 2

    private let defaults: UserDefaults
    private let build: String
    private var now: [String: TVSupply] = [:]
    /// The TVs whose turn says something about the TV and not only about tonight's network.
    private var telling: Set<String> = []

    init(defaults: UserDefaults = .standard, build: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") {
        self.defaults = defaults
        self.build = build
    }

    func supply(for tv: String) -> TVSupply {
        if let now = now[tv] { return now }
        guard let entry = entries[tv], entry.build == build, entry.times >= Self.times else { return .asPlayed }
        return TVSupply(rawValue: entry.supply) ?? .asPlayed
    }

    /// The TV is given `supply` from here on. `isLasting` when it could not play what it had at all, rather than badly.
    func turn(_ tv: String, to supply: TVSupply, isLasting: Bool) {
        now[tv] = supply
        if isLasting { telling.insert(tv) } else { telling.remove(tv) }
    }

    /// The TV plays what it was turned to after all else failed, so that is what it gets on with.
    func settle(_ tv: String) {
        guard let supply = now[tv], telling.remove(tv) != nil else { return }
        var entries = entries
        let known = entries[tv].flatMap { $0.build == build && $0.supply == supply.rawValue ? $0.times : nil } ?? 0
        entries[tv] = Entry(build: build, supply: supply.rawValue, times: known + 1)
        defaults.set(try? JSONEncoder().encode(entries.filter { $0.value.build == build }), forKey: Self.key)
    }

    private var entries: [String: Entry] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }
}
