import Foundation

/// How a streamer streams, read from their recent broadcasts: how often and how long, which days, when they usually go
/// live in the viewer's time zone, and what they play.
public nonisolated struct StreamHabits: Sendable, Equatable {
    public nonisolated struct Category: Sendable, Equatable, Hashable {
        public let id: String
        public let name: String
        public let hours: Double
        public let share: Double
        public let boxArtURL: URL?

        public init(id: String, name: String, hours: Double, share: Double, boxArtURL: URL? = nil) {
            self.id = id
            self.name = name
            self.hours = hours
            self.share = share
            self.boxArtURL = boxArtURL
        }
    }

    /// The broadcasts read, at least ``minimumBroadcasts``.
    public let broadcasts: Int
    /// The days from the first broadcast read to now.
    public let spanDays: Int
    public let averageLength: TimeInterval
    public let longest: TimeInterval
    public let totalHours: Double
    public let perWeek: Double
    /// Broadcasts begun on each weekday, Sunday first as `Calendar.weekday` counts.
    public let weekdays: [Int]
    /// The hour of the day most broadcasts begin in, 0 to 23 in the calendar's time zone.
    public let usualStartHour: Int?
    public let categories: [Category]

    public static let minimumBroadcasts = 3

    public init(broadcasts: Int, spanDays: Int, averageLength: TimeInterval, longest: TimeInterval, totalHours: Double, perWeek: Double,
                weekdays: [Int], usualStartHour: Int?, categories: [Category]) {
        self.broadcasts = broadcasts
        self.spanDays = spanDays
        self.averageLength = averageLength
        self.longest = longest
        self.totalHours = totalHours
        self.perWeek = perWeek
        self.weekdays = weekdays
        self.usualStartHour = usualStartHour
        self.categories = categories
    }

    /// The habits in `broadcasts` up to `now`, or nil for fewer than ``minimumBroadcasts``. Twitch keeps past broadcasts
    /// seven to sixty days, so the span is what was kept, not the whole career. A category's share is of hours streamed;
    /// the usual start is the busiest hour, with its neighbours counted half so 21:58 and 22:05 agree.
    public static func read(_ broadcasts: [StreamerProfile.Broadcast], now: Date, calendar: Calendar, topCategories: Int = 5) -> StreamHabits? {
        let past = broadcasts.filter { $0.startedAt <= now && $0.length > 0 }
        guard past.count >= minimumBroadcasts, let first = past.map(\.startedAt).min() else { return nil }
        let span = max(1, Int(ceil(now.timeIntervalSince(first) / 86_400)))
        let total = past.reduce(0) { $0 + $1.length }
        var weekdays = Array(repeating: 0, count: 7)
        var hours = Array(repeating: 0, count: 24)
        for broadcast in past {
            weekdays[calendar.component(.weekday, from: broadcast.startedAt) - 1] += 1
            hours[calendar.component(.hour, from: broadcast.startedAt)] += 1
        }
        let smoothed = (0..<24).map { hour in Double(hours[hour]) + Double(hours[(hour + 23) % 24] + hours[(hour + 1) % 24]) / 2 }
        let usual = smoothed.indices.max { smoothed[$0] < smoothed[$1] || (smoothed[$0] == smoothed[$1] && hours[$0] < hours[$1]) }

        var byGame: [String: (name: String, seconds: TimeInterval, art: URL?)] = [:]
        for broadcast in past where !broadcast.gameName.isEmpty {
            let key = broadcast.gameID.isEmpty ? broadcast.gameName : broadcast.gameID
            let entry = byGame[key] ?? (broadcast.gameName, 0, broadcast.boxArtURL)
            byGame[key] = (entry.name, entry.seconds + broadcast.length, entry.art ?? broadcast.boxArtURL)
        }
        let categories = byGame
            .sorted { $0.value.seconds != $1.value.seconds ? $0.value.seconds > $1.value.seconds : $0.value.name < $1.value.name }
            .prefix(topCategories)
            .map { key, value in
                Category(id: key == value.name ? "" : key, name: value.name, hours: value.seconds / 3600, share: value.seconds / total, boxArtURL: value.art)
            }
        return StreamHabits(
            broadcasts: past.count,
            spanDays: span,
            averageLength: total / Double(past.count),
            longest: past.map(\.length).max() ?? 0,
            totalHours: total / 3600,
            perWeek: Double(past.count) / max(Double(span), 7) * 7,
            weekdays: weekdays,
            usualStartHour: usual,
            categories: categories
        )
    }
}
