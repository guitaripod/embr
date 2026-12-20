import Foundation

/// The orders a viewer can put search results in.
public nonisolated enum SearchSort: String, Sendable, CaseIterable, Codable {
    case relevance
    case viewers
    case newest
    case name
}

/// The people watching a category's streams Embr has seen, and how many of those streams there are.
public nonisolated struct CategoryLiveTotal: Sendable, Equatable, Hashable {
    public let viewers: Int
    public let channels: Int

    public init(viewers: Int, channels: Int) {
        self.viewers = viewers
        self.channels = channels
    }
}

/// A category in search results with what is known of it live: the people watching its biggest streams, and how
/// many of those streams there are.
public nonisolated struct RankedCategory: Sendable, Equatable, Hashable, Identifiable {
    public let category: GameCategory
    public let viewers: Int
    public let liveChannels: Int
    public let match: SearchMatch

    public var id: String { category.id }

    public init(category: GameCategory, viewers: Int, liveChannels: Int, match: SearchMatch) {
        self.category = category
        self.viewers = viewers
        self.liveChannels = liveChannels
        self.match = match
    }
}

/// A channel in search results with its live stream when it has one.
public nonisolated struct RankedChannel: Sendable, Equatable, Hashable, Identifiable {
    public let channel: ChannelInfo
    public let stream: LiveStream?
    public let match: SearchMatch

    public var id: String { channel.id }
    public var viewers: Int { stream?.viewerCount ?? 0 }
    public var isLive: Bool { channel.isLive || stream != nil }

    public init(channel: ChannelInfo, stream: LiveStream?, match: SearchMatch) {
        self.channel = channel
        self.stream = stream
        self.match = match
    }
}

/// Orders what Twitch's search returns by what the viewer most likely meant. Twitch ranks channels and categories
/// loosely (a search for "god of war" leads with a Counter-Strike channel named after it, and lists the same game
/// twice); here the name's match comes first, then how many people are watching it live now, then the viewer's own
/// channels and categories, with Twitch's order as the last word.
public nonisolated enum SearchRanking {
    /// Live viewers and stream counts per category, from one page of streams across several categories.
    public static func liveTotals(_ streams: [LiveStream]) -> [String: CategoryLiveTotal] {
        var totals: [String: CategoryLiveTotal] = [:]
        var seen = Set<String>()
        for stream in streams where !stream.gameID.isEmpty && seen.insert(stream.id).inserted {
            let current = totals[stream.gameID] ?? CategoryLiveTotal(viewers: 0, channels: 0)
            totals[stream.gameID] = CategoryLiveTotal(viewers: current.viewers + stream.viewerCount, channels: current.channels + 1)
        }
        return totals
    }

    /// The categories best first, with Twitch's duplicates (two "God of War: Ghost of Sparta", the same art) folded
    /// into the one people are watching.
    public static func categories(
        _ categories: [GameCategory],
        query: String,
        live: [String: CategoryLiveTotal],
        taste: [String: Double] = [:],
        sort: SearchSort = .relevance
    ) -> [RankedCategory] {
        let count = max(1, categories.count)
        var scored: [(ranked: RankedCategory, score: Double, order: Int)] = []
        var seen: [String: Int] = [:]
        for (order, category) in categories.enumerated() {
            let totals = live[category.id] ?? CategoryLiveTotal(viewers: 0, channels: 0)
            let match = SearchText.match(query, in: category.name)
            let ranked = RankedCategory(category: category, viewers: totals.viewers, liveChannels: totals.channels, match: match)
            let score = match.weight
                + 0.35 * popularity(totals.viewers)
                + 0.15 * min(1, taste[category.id] ?? 0)
                + 0.1 * (1 - Double(order) / Double(count))
            let key = SearchText.normalized(category.name)
            if let existing = seen[key] {
                if totals.viewers > scored[existing].ranked.viewers {
                    scored[existing] = (ranked, max(score, scored[existing].score), scored[existing].order)
                }
                continue
            }
            seen[key] = scored.count
            scored.append((ranked, score, order))
        }
        return scored.sorted { lhs, rhs in
            switch sort {
            case .relevance, .newest:
                if lhs.score != rhs.score { return lhs.score > rhs.score }
            case .viewers:
                if lhs.ranked.viewers != rhs.ranked.viewers { return lhs.ranked.viewers > rhs.ranked.viewers }
            case .name:
                let order = lhs.ranked.category.name.localizedStandardCompare(rhs.ranked.category.name)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return lhs.order < rhs.order
        }.map(\.ranked)
    }

    /// The channels best first: a name that answers the search (a name typed whole is someone looked for by name, and
    /// leads even offline), then live ahead of offline and by audience, then the channels the viewer already keeps. Under a language, only channels streaming in it.
    public static func channels(
        _ channels: [ChannelInfo],
        query: String,
        streams: [String: LiveStream],
        known: Set<String> = [],
        sort: SearchSort = .relevance,
        language: String? = nil
    ) -> [RankedChannel] {
        let count = max(1, channels.count)
        var seen = Set<String>()
        var scored: [(ranked: RankedChannel, score: Double, order: Int)] = []
        for (order, channel) in channels.enumerated() where seen.insert(channel.id).inserted {
            let stream = streams[channel.id]
            if let language, Self.language(of: channel, stream: stream) != language { continue }
            let nameMatch = max(
                SearchText.match(query, in: channel.broadcasterLogin),
                SearchText.match(query, in: channel.broadcasterName))
            let elsewhere = max(SearchText.match(query, in: channel.gameName), SearchText.match(query, in: channel.title))
            let ranked = RankedChannel(channel: channel, stream: stream, match: max(nameMatch, elsewhere))
            let score = nameMatch.weight
                + (nameMatch == .exact ? 0.6 : 0)
                + 0.4 * elsewhere.weight
                + (ranked.isLive ? 0.25 : 0)
                + 0.3 * popularity(ranked.viewers)
                + (known.contains(channel.id) ? 0.2 : 0)
                + 0.1 * (1 - Double(order) / Double(count))
            scored.append((ranked, score, order))
        }
        return scored.sorted { lhs, rhs in
            switch sort {
            case .relevance:
                if lhs.score != rhs.score { return lhs.score > rhs.score }
            case .viewers:
                if lhs.ranked.isLive != rhs.ranked.isLive { return lhs.ranked.isLive }
                if lhs.ranked.viewers != rhs.ranked.viewers { return lhs.ranked.viewers > rhs.ranked.viewers }
            case .newest:
                let left = lhs.ranked.stream?.startedAt ?? .distantPast
                let right = rhs.ranked.stream?.startedAt ?? .distantPast
                if left != right { return left > right }
            case .name:
                let order = displayName(lhs.ranked.channel).localizedStandardCompare(displayName(rhs.ranked.channel))
                if order != .orderedSame { return order == .orderedAscending }
            }
            return lhs.order < rhs.order
        }.map(\.ranked)
    }

    /// Live streams in the order the viewer asked for, Twitch's (by audience) for relevance.
    public static func streams(_ streams: [LiveStream], sort: SearchSort, language: String? = nil) -> [LiveStream] {
        let kept = language.map { wanted in streams.filter { baseLanguage($0.language) == wanted } } ?? streams
        switch sort {
        case .relevance, .viewers:
            return kept.enumerated().sorted { lhs, rhs in
                lhs.element.viewerCount != rhs.element.viewerCount ? lhs.element.viewerCount > rhs.element.viewerCount : lhs.offset < rhs.offset
            }.map(\.element)
        case .newest:
            return kept.sorted { $0.startedAt > $1.startedAt }
        case .name:
            return kept.sorted { $0.userName.localizedStandardCompare($1.userName) == .orderedAscending }
        }
    }

    /// The languages results are in with how many results each has, most first, for offering a language filter.
    public static func languages(channels: [ChannelInfo], streams: [LiveStream]) -> [(code: String, count: Int)] {
        var counts: [String: Int] = [:]
        var seen = Set<String>()
        for channel in channels where seen.insert(channel.id).inserted {
            let code = baseLanguage(channel.language)
            if !code.isEmpty { counts[code, default: 0] += 1 }
        }
        for stream in streams where seen.insert(stream.userID).inserted {
            let code = baseLanguage(stream.language)
            if !code.isEmpty { counts[code, default: 0] += 1 }
        }
        return counts.map { ($0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.code < $1.code }
    }

    /// The best category to show live streams from under the results: one whose name the search names outright, or
    /// begins, and has people watching.
    public static func spotlight(_ ranked: [RankedCategory]) -> RankedCategory? {
        ranked.first { $0.match >= .prefix && $0.liveChannels > 0 }
            ?? ranked.first { $0.match >= .allWords && $0.liveChannels > 0 }
    }

    /// `viewers` on a scale of 0 to 1 that grows with each tenfold: 10 watching is 0.2, 1,000 is 0.6, 100,000 is 1.
    public static func popularity(_ viewers: Int) -> Double {
        guard viewers > 0 else { return 0 }
        return min(1, log10(Double(viewers) + 1) / 5)
    }

    /// "en-GB" read as "en", the way Twitch tags a stream's language.
    public static func baseLanguage(_ code: String) -> String {
        String(code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
    }

    private static func language(of channel: ChannelInfo, stream: LiveStream?) -> String {
        baseLanguage(stream?.language ?? channel.language)
    }

    private static func displayName(_ channel: ChannelInfo) -> String {
        channel.broadcasterName.isEmpty ? channel.broadcasterLogin : channel.broadcasterName
    }
}
