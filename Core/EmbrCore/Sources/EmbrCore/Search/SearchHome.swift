import Foundation

/// What Search shows before anything is typed, worked out from what the viewer does: the channels they keep that are
/// live now, live streams in the categories they watch from channels they have not met yet, those categories, and
/// the ones climbing Twitch right now. Every input is read on the device or from Twitch's public lists; nothing about
/// the viewer leaves it.
public nonisolated struct SearchHome: Sendable, Equatable {
    public let jumpBackIn: [LiveStream]
    public let forYou: [LiveStream]
    public let yourCategories: [RankedCategory]
    public let rising: [RisingCategory]

    public init(jumpBackIn: [LiveStream], forYou: [LiveStream], yourCategories: [RankedCategory], rising: [RisingCategory]) {
        self.jumpBackIn = jumpBackIn
        self.forYou = forYou
        self.yourCategories = yourCategories
        self.rising = rising
    }

    /// The viewer's own channels: favorites, follows and the newest-first watch history.
    public nonisolated struct Circle: Sendable, Equatable {
        public let favorites: Set<String>
        public let followed: Set<String>
        public let watched: [String]

        public init(favorites: Set<String>, followed: Set<String>, watched: [String]) {
            self.favorites = favorites
            self.followed = followed
            self.watched = watched
        }

        public var all: Set<String> { favorites.union(followed).union(watched) }

        /// How close the viewer is to a channel: a favorite most, a follow less, and a channel watched by how
        /// recently, the latest counting as much as a follow and each older one a little less.
        public func affinity(_ id: String) -> Double {
            var score = 0.0
            if favorites.contains(id) { score += 3 }
            if followed.contains(id) { score += 1.5 }
            if let index = watched.firstIndex(of: id) { score += 1.5 * pow(0.85, Double(index)) }
            return score
        }
    }

    public static let jumpBackInLimit = 12
    public static let forYouLimit = 12
    public static let categoriesLimit = 12
    /// A stream that started this recently is news: it is lifted toward the front.
    public static let freshWindow: TimeInterval = 30 * 60

    public static func plan(
        circle: Circle,
        ownLive: [LiveStream],
        taste: [WeightedCategory],
        tasteStreams: [LiveStream],
        rising: [RisingCategory],
        languages: [String],
        now: Date = Date()
    ) -> SearchHome {
        let wanted = Set(languages.map(SearchRanking.baseLanguage).filter { !$0.isEmpty })
        return SearchHome(
            jumpBackIn: jumpBackIn(circle: circle, live: ownLive, now: now),
            forYou: forYou(circle: circle, taste: taste, streams: tasteStreams, languages: wanted, now: now),
            yourCategories: categories(taste: taste, streams: tasteStreams + ownLive),
            rising: rising
        )
    }

    /// The viewer's live channels, closest first, a stream that just started lifted as far as a favorite.
    static func jumpBackIn(circle: Circle, live: [LiveStream], now: Date) -> [LiveStream] {
        var seen = Set<String>()
        let unique = live.filter { circle.all.contains($0.userID) && seen.insert($0.userID).inserted }
        return unique
            .map { stream -> (LiveStream, Double) in
                let fresh = now.timeIntervalSince(stream.startedAt) < freshWindow ? 2.0 : 0
                return (stream, circle.affinity(stream.userID) + fresh + 0.5 * SearchRanking.popularity(stream.viewerCount))
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.viewerCount > $1.0.viewerCount }
            .prefix(jumpBackInLimit)
            .map(\.0)
    }

    /// Streams to try: in the viewer's categories, from channels they do not keep, in a language they read. Each pick
    /// lowers the next from its category, so one game the viewer binges cannot fill the row. Mid-sized streams are
    /// not punished for their size: the audience counts by its order of magnitude only.
    static func forYou(circle: Circle, taste: [WeightedCategory], streams: [LiveStream], languages: Set<String>, now: Date) -> [LiveStream] {
        let weights = Dictionary(taste.map { ($0.category.id, $0.weight) }, uniquingKeysWith: max)
        let known = circle.all
        var seen = Set<String>()
        var pool: [(stream: LiveStream, score: Double)] = []
        for stream in streams where !known.contains(stream.userID) && !stream.isMature && seen.insert(stream.userID).inserted {
            guard let weight = weights[stream.gameID] else { continue }
            let language = SearchRanking.baseLanguage(stream.language)
            let readable = languages.isEmpty || languages.contains(language) || language == "other"
            let fresh = now.timeIntervalSince(stream.startedAt) < freshWindow ? 0.1 : 0
            let score = weight * (0.55 + 0.45 * SearchRanking.popularity(stream.viewerCount)) * (readable ? 1 : 0.3) + fresh
            pool.append((stream, score))
        }
        var picked: [LiveStream] = []
        var perCategory: [String: Int] = [:]
        while picked.count < forYouLimit, !pool.isEmpty {
            var bestIndex = 0
            var bestScore = -Double.infinity
            for (index, candidate) in pool.enumerated() {
                let score = candidate.score * pow(0.55, Double(perCategory[candidate.stream.gameID] ?? 0))
                if score > bestScore {
                    bestScore = score
                    bestIndex = index
                }
            }
            let chosen = pool.remove(at: bestIndex).stream
            perCategory[chosen.gameID, default: 0] += 1
            picked.append(chosen)
        }
        return picked
    }

    /// The viewer's categories in the order they lean to them, each with who is live in it among the streams seen.
    static func categories(taste: [WeightedCategory], streams: [LiveStream]) -> [RankedCategory] {
        let totals = SearchRanking.liveTotals(streams)
        return taste.prefix(categoriesLimit).map { item in
            let total = totals[item.category.id] ?? CategoryLiveTotal(viewers: 0, channels: 0)
            return RankedCategory(category: item.category, viewers: total.viewers, liveChannels: total.channels, match: .none)
        }
    }
}
