import Foundation

/// The channel an Activity item belongs to.
public nonisolated struct ActivityChannel: Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let login: String
    public let name: String

    public init(id: String, login: String, name: String) {
        self.id = id
        self.login = login
        self.name = name
    }
}

/// What the viewer's channels did beyond going live, read from Helix, the emote services, IGDB and Twitch's status page:
/// each function takes what was fetched (and what was known before) and says what is news.
public nonisolated enum ActivityRadar {

    /// Highlights and uploads published since the last look; past broadcasts come with every stream and are not news.
    public static func newVideos(_ videos: [VideoOnDemand], channel: ActivityChannel, since: Date) -> [LiveAlert] {
        videos
            .filter { ($0.type == "highlight" || $0.type == "upload") && $0.publishedAt > since }
            .map { video in
                LiveAlert(
                    id: "video-\(video.id)",
                    kind: .video,
                    channelID: channel.id,
                    login: channel.login,
                    name: channel.name,
                    streamID: "",
                    title: video.title,
                    gameName: video.type,
                    startedAt: video.publishedAt,
                    at: video.publishedAt,
                    viewerCount: video.viewCount,
                    thumbnailURLTemplate: "",
                    extra: LiveAlert.Extra(
                        itemID: video.id,
                        imageURLs: [video.thumbnailURLTemplate.replacingOccurrences(of: "%{width}", with: "320").replacingOccurrences(of: "%{height}", with: "180")],
                        count: video.durationSeconds,
                        url: "https://www.twitch.tv/videos/\(video.id)"
                    )
                )
            }
    }

    public static let clipWindow: TimeInterval = 24 * 3_600
    public static let clipFloor = 500

    /// The channel's clip of the last day that is running far ahead of its others: at least 500 views and three times
    /// the channel's usual, or 1,000 views when there is too little to compare with.
    public static func risingClip(_ clips: [Clip], channel: ActivityChannel, now: Date) -> LiveAlert? {
        let fresh = clips.filter { now.timeIntervalSince($0.createdAt) <= clipWindow }
        guard let top = fresh.max(by: { $0.viewCount < $1.viewCount }), top.viewCount >= clipFloor else { return nil }
        let others = clips.filter { $0.id != top.id }.map(\.viewCount).sorted()
        if others.count >= 3 {
            let median = others[others.count / 2]
            guard top.viewCount >= max(clipFloor, median * 3) else { return nil }
        } else {
            guard top.viewCount >= clipFloor * 2 else { return nil }
        }
        return LiveAlert(
            id: "clip-\(top.id)",
            kind: .clip,
            channelID: channel.id,
            login: channel.login,
            name: channel.name,
            streamID: "",
            title: top.title,
            gameName: top.creatorName,
            startedAt: top.createdAt,
            at: top.createdAt,
            viewerCount: top.viewCount,
            thumbnailURLTemplate: "",
            extra: LiveAlert.Extra(itemID: top.id, imageURLs: top.thumbnailURL.map { [$0.absoluteString] } ?? [], count: top.viewCount, url: top.url?.absoluteString ?? "")
        )
    }

    /// Emotes a channel added since the last look, across Twitch, 7TV, BTTV and FFZ; the first look only remembers.
    public static func addedEmotes(previous: Set<String>?, current: [Emote], channel: ActivityChannel, now: Date) -> (known: Set<String>, alert: LiveAlert?) {
        let ids = Set(current.map { "\($0.provider.rawValue):\($0.id)" })
        guard let previous, !current.isEmpty else { return (ids, nil) }
        let added = current.filter { !previous.contains("\($0.provider.rawValue):\($0.id)") }
        guard !added.isEmpty, added.count < 60 else { return (ids, nil) }
        let shown = added.prefix(8)
        let alert = LiveAlert(
            id: "emotes-\(channel.id)-" + String(added.map(\.id).sorted().joined(separator: ",").prefix(160)),
            kind: .emotes,
            channelID: channel.id,
            login: channel.login,
            name: channel.name,
            streamID: "",
            title: shown.map(\.name).joined(separator: " "),
            gameName: Set(added.map(\.provider.rawValue)).sorted().joined(separator: ","),
            startedAt: now,
            at: now,
            viewerCount: 0,
            thumbnailURLTemplate: "",
            extra: LiveAlert.Extra(imageURLs: shown.compactMap { ($0.images.urlsByScale[.x2] ?? $0.images.urlsByScale[.x1])?.absoluteString }, count: added.count)
        )
        return (ids, alert)
    }

    /// The biggest audience Embr has seen each channel draw, and since when it has been watching, so a record means
    /// something: a week of looks at least.
    public nonisolated struct AudienceBook: Codable, Sendable, Equatable {
        public nonisolated struct Peak: Codable, Sendable, Equatable {
            public var viewers: Int
            public var since: Date
            public var recordedStream: String
        }

        public var peaks: [String: Peak]

        public init(peaks: [String: Peak] = [:]) {
            self.peaks = peaks
        }
    }

    public static let recordWatch: TimeInterval = 7 * 86_400
    public static let recordLift = 1.2
    public static let recordFloor = 30

    /// Notes each stream's audience and tells which ones beat their channel's best by a fifth, once a stream.
    public static func records(book: AudienceBook, streams: [LiveStream], now: Date) -> (book: AudienceBook, alerts: [LiveAlert]) {
        var next = book
        var alerts: [LiveAlert] = []
        for stream in streams {
            guard var peak = next.peaks[stream.userID] else {
                next.peaks[stream.userID] = AudienceBook.Peak(viewers: stream.viewerCount, since: now, recordedStream: "")
                continue
            }
            if stream.viewerCount > peak.viewers {
                let beaten = peak.viewers
                let watchedLongEnough = now.timeIntervalSince(peak.since) >= recordWatch
                let lifted = Double(stream.viewerCount) >= Double(beaten) * recordLift && stream.viewerCount >= recordFloor
                if watchedLongEnough, lifted, peak.recordedStream != stream.id {
                    alerts.append(LiveAlert(
                        id: "record-\(stream.id)",
                        kind: .record,
                        channelID: stream.userID,
                        login: stream.userLogin,
                        name: stream.userName,
                        streamID: stream.id,
                        title: stream.title,
                        gameName: stream.gameName,
                        startedAt: stream.startedAt,
                        at: now,
                        viewerCount: stream.viewerCount,
                        thumbnailURLTemplate: stream.thumbnailURLTemplate,
                        extra: LiveAlert.Extra(count: beaten)
                    ))
                    peak.recordedStream = stream.id
                }
                peak.viewers = stream.viewerCount
                next.peaks[stream.userID] = peak
            }
        }
        return (next, alerts)
    }

    /// A scheduled stream in the next day and a half, or one the channel called off.
    public nonisolated struct Upcoming: Codable, Sendable, Equatable, Hashable, Identifiable {
        public let id: String
        public let channel: ActivityChannel
        public let title: String
        public let category: String
        public let start: Date
        public let end: Date?
        public let isCanceled: Bool

        public init(id: String, channel: ActivityChannel, title: String, category: String, start: Date, end: Date?, isCanceled: Bool) {
            self.id = id
            self.channel = channel
            self.title = title
            self.category = category
            self.start = start
            self.end = end
            self.isCanceled = isCanceled
        }
    }

    public static let upcomingHorizon: TimeInterval = 36 * 3_600

    public static func upcoming(_ schedules: [(channel: ActivityChannel, segments: [ScheduleSegment])], live: Set<String>, now: Date) -> [Upcoming] {
        var result: [Upcoming] = []
        for (channel, segments) in schedules where !live.contains(channel.id) {
            guard let next = segments
                .filter({ $0.startTime > now.addingTimeInterval(-15 * 60) && $0.startTime < now.addingTimeInterval(upcomingHorizon) })
                .min(by: { $0.startTime < $1.startTime }) else { continue }
            let canceled = next.canceledUntil.map { $0 >= next.startTime } ?? false
            result.append(Upcoming(id: next.id, channel: channel, title: next.title, category: next.categoryName ?? "", start: next.startTime, end: next.endTime, isCanceled: canceled))
        }
        return result.sorted { $0.start < $1.start }
    }

    /// Which channels streamed which game in the last month, by Twitch category id.
    public nonisolated struct GameTally: Codable, Sendable, Equatable {
        public var seen: [String: [String: Date]]
        public var names: [String: String]

        public init(seen: [String: [String: Date]] = [:], names: [String: String] = [:]) {
            self.seen = seen
            self.names = names
        }

        public static let window: TimeInterval = 30 * 86_400

        public mutating func note(_ streams: [LiveStream], now: Date) {
            for stream in streams where !stream.gameID.isEmpty {
                seen[stream.gameID, default: [:]][stream.userID] = now
                names[stream.gameID] = stream.gameName
            }
            for (game, channels) in seen {
                let kept = channels.filter { now.timeIntervalSince($0.value) <= Self.window }
                seen[game] = kept.isEmpty ? nil : kept
                if kept.isEmpty { names[game] = nil }
            }
        }

        /// Categories most of the viewer's channels play, busiest first, leaving out the ones that are not games.
        public func games(limit: Int) -> [(id: String, channels: Int)] {
            var games: [(id: String, channels: Int)] = []
            for (game, channels) in seen where !Self.notGames.contains(names[game] ?? "") {
                games.append((id: game, channels: channels.count))
            }
            games.sort { lhs, rhs in
                if lhs.channels != rhs.channels { return lhs.channels > rhs.channels }
                return lhs.id < rhs.id
            }
            return Array(games.prefix(limit))
        }

        static let notGames: Set<String> = ["Just Chatting", "IRL", "Music", "Art", "Talk Shows & Podcasts", "Special Events", "Sports", "ASMR", "Software and Game Development", "Science & Technology", "Pools, Hot Tubs, and Beaches", "Travel & Outdoors", "Food & Drink", "Makers & Crafting", "Politics", "Fitness & Health"]
    }

    /// A game (or an expansion of one) that the viewer's channels play, coming out in the next week or out today.
    public nonisolated struct Release: Codable, Sendable, Equatable, Hashable, Identifiable {
        public let id: Int
        public let name: String
        public let parentName: String
        public let coverURL: String
        public let date: Date
        public let channels: Int

        public init(id: Int, name: String, parentName: String, coverURL: String, date: Date, channels: Int) {
            self.id = id
            self.name = name
            self.parentName = parentName
            self.coverURL = coverURL
            self.date = date
            self.channels = channels
        }
    }

    /// The IGDB query for games among `igdbIDs`, and expansions of them, first released between `from` and `to`.
    public static func releaseQuery(igdbIDs: [Int], from: Date, to: Date) -> String {
        let ids = igdbIDs.map(String.init).joined(separator: ",")
        return "fields name,first_release_date,cover.image_id,parent_game,parent_game.name,version_parent; "
            + "where (id = (\(ids)) | parent_game = (\(ids)) | version_parent = (\(ids))) "
            + "& first_release_date >= \(Int(from.timeIntervalSince1970)) & first_release_date < \(Int(to.timeIntervalSince1970)); "
            + "sort first_release_date asc; limit 30;"
    }

    nonisolated struct IGDBGame: Decodable {
        struct Cover: Decodable { let image_id: String? }
        struct Parent: Decodable { let id: Int; let name: String? }
        let id: Int
        let name: String
        let first_release_date: Int?
        let cover: Cover?
        let parent_game: Parent?
        let version_parent: Int?
    }

    /// Reads IGDB's answer, crediting each game with the channels that play it or the game it expands.
    public static func releases(from data: Data, channelsByIGDB: [Int: Int]) throws -> [Release] {
        try JSONDecoder().decode([IGDBGame].self, from: data).compactMap { game in
            guard let date = game.first_release_date else { return nil }
            let family = [game.id, game.parent_game?.id, game.version_parent].compactMap { $0 }
            let channels = family.compactMap { channelsByIGDB[$0] }.max() ?? 0
            guard channels > 0 else { return nil }
            let cover = game.cover?.image_id.map { "https://images.igdb.com/igdb/image/upload/t_cover_big/\($0).jpg" } ?? ""
            return Release(id: game.id, name: game.name, parentName: game.parent_game?.name ?? "", coverURL: cover, date: Date(timeIntervalSince1970: TimeInterval(date)), channels: channels)
        }
    }

    /// A release that is out today becomes an item on the timeline.
    public static func releaseAlert(_ release: Release) -> LiveAlert {
        LiveAlert(
            id: "release-\(release.id)",
            kind: .release,
            channelID: "",
            login: "",
            name: release.name,
            streamID: "",
            title: release.name,
            gameName: release.parentName,
            startedAt: release.date,
            at: release.date,
            viewerCount: 0,
            thumbnailURLTemplate: "",
            extra: LiveAlert.Extra(itemID: String(release.id), imageURLs: release.coverURL.isEmpty ? [] : [release.coverURL], count: release.channels)
        )
    }

    /// Twitch's own status page: what is not working right now.
    public nonisolated struct TwitchStatus: Decodable, Sendable, Equatable {
        public nonisolated struct Component: Decodable, Sendable, Equatable {
            public let name: String
            public let status: String
        }

        public nonisolated struct Incident: Decodable, Sendable, Equatable {
            public let name: String
            public let status: String
            public let shortlink: String?
        }

        public let components: [Component]
        public let incidents: [Incident]

        /// The parts that are down or slow, in the page's order.
        public var troubled: [Component] {
            components.filter { $0.status != "operational" && $0.status != "under_maintenance" }
        }

        public var isTroubled: Bool { !troubled.isEmpty || incidents.contains { $0.status != "resolved" && $0.status != "postmortem" } }

        public static func decode(_ data: Data) throws -> TwitchStatus {
            try JSONDecoder().decode(TwitchStatus.self, from: data)
        }
    }
}
