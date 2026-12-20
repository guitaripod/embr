import Foundation

/// A clip kept in the Library, with when it was kept.
public nonisolated struct SavedClip: Sendable, Equatable, Hashable, Identifiable {
    public let clip: Clip
    public let savedAt: Date

    public var id: String { clip.id }

    public init(clip: Clip, savedAt: Date) {
        self.clip = clip
        self.savedAt = savedAt
    }
}

/// A past broadcast kept to watch later, with when it was kept.
public nonisolated struct SavedVideo: Sendable, Equatable, Hashable, Identifiable {
    public let video: VideoOnDemand
    public let savedAt: Date

    public var id: String { video.id }

    public init(video: VideoOnDemand, savedAt: Date) {
        self.video = video
        self.savedAt = savedAt
    }
}

/// How far into a past broadcast the viewer got, and when.
public nonisolated struct VideoProgress: Sendable, Equatable, Hashable, Identifiable {
    public let video: VideoOnDemand
    public let position: TimeInterval
    public let updatedAt: Date

    public var id: String { video.id }

    public var duration: TimeInterval { TimeInterval(video.durationSeconds) }

    public var fraction: Double { VideoResume.fraction(position: position, duration: duration) }

    public var isFinished: Bool { VideoResume.isFinished(position: position, duration: duration) }

    public init(video: VideoOnDemand, position: TimeInterval, updatedAt: Date) {
        self.video = video
        self.position = position
        self.updatedAt = updatedAt
    }
}

/// The orders the saved clips can be read in.
public nonisolated enum SavedClipOrder: String, Sendable, CaseIterable, Codable {
    case recentlySaved
    case mostViewed
    case newest
    case longest
}

/// A channel the saved clips come from, with how many of them it has.
public nonisolated struct ClipShelfChannel: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let count: Int
}

/// Arranges the Library: the saved clips filtered by channel and search and put in order, the channels to filter by,
/// the videos to continue, and what is new from the viewer's favorites.
public nonisolated enum LibraryShelf {
    /// How long a video left part way through stays in Continue Watching.
    public static let continueMemory: TimeInterval = 60 * 86_400
    /// How far back New from Favorites looks.
    public static let freshWindow: TimeInterval = 7 * 86_400
    public static let continueLimit = 20
    public static let freshLimit = 16

    /// The saved clips from `channelID` (every channel when nil) that answer `query`, in `order`. A search keeps the
    /// clips whose title, channel or clipper holds every word of it, the closest matches first and `order` among equals.
    public static func clips(
        _ saved: [SavedClip],
        order: SavedClipOrder,
        channelID: String? = nil,
        query: String = ""
    ) -> [SavedClip] {
        let inChannel = channelID.map { id in saved.filter { $0.clip.broadcasterID == id } } ?? saved
        let ordered = inChannel.sorted { lhs, rhs in precedes(lhs, rhs, order: order) }
        guard !SearchText.normalized(query).isEmpty else { return ordered }
        let scored = ordered.enumerated().compactMap { index, item -> (Int, SearchMatch, SavedClip)? in
            let match = Self.match(query, item.clip)
            return match > .someWords ? (index, match, item) : nil
        }
        return scored.sorted { lhs, rhs in lhs.1 == rhs.1 ? lhs.0 < rhs.0 : lhs.1 > rhs.1 }.map(\.2)
    }

    /// The channels the saved clips come from, the one with the most first, then the one saved from last.
    public static func channels(_ saved: [SavedClip]) -> [ClipShelfChannel] {
        var counts: [String: Int] = [:]
        var names: [String: String] = [:]
        var latest: [String: Date] = [:]
        for item in saved {
            let id = item.clip.broadcasterID
            counts[id, default: 0] += 1
            if latest[id].map({ item.savedAt > $0 }) ?? true {
                latest[id] = item.savedAt
                names[id] = item.clip.broadcasterName
            }
        }
        return counts.keys.sorted { lhs, rhs in
            if counts[lhs] != counts[rhs] { return counts[lhs, default: 0] > counts[rhs, default: 0] }
            if latest[lhs] != latest[rhs] { return latest[lhs, default: .distantPast] > latest[rhs, default: .distantPast] }
            return lhs < rhs
        }.map { ClipShelfChannel(id: $0, name: names[$0] ?? $0, count: counts[$0] ?? 0) }
    }

    /// The saved videos that answer `query`, kept last first.
    public static func videos(_ saved: [SavedVideo], query: String = "") -> [SavedVideo] {
        let ordered = saved.sorted { lhs, rhs in lhs.savedAt == rhs.savedAt ? lhs.id < rhs.id : lhs.savedAt > rhs.savedAt }
        guard !SearchText.normalized(query).isEmpty else { return ordered }
        return ordered.filter { item in
            [item.video.title, item.video.userName, item.video.userLogin].contains { SearchText.match(query, in: $0) > .someWords }
        }
    }

    /// The videos to continue: left part way through within ``continueMemory``, the one watched last first.
    public static func continueWatching(_ progress: [VideoProgress], now: Date) -> [VideoProgress] {
        progress
            .filter { VideoResume.isInProgress(position: $0.position, duration: $0.duration) }
            .filter { now.timeIntervalSince($0.updatedAt) < continueMemory }
            .sorted { lhs, rhs in lhs.updatedAt == rhs.updatedAt ? lhs.id < rhs.id : lhs.updatedAt > rhs.updatedAt }
            .prefix(continueLimit)
            .map { $0 }
    }

    /// What is new from the favorites: each favorite's latest past broadcast or highlight from the last week, that the
    /// viewer has not started, the newest first. One per channel, so a channel that streams every day does not fill it.
    public static func fresh(
        _ videos: [VideoOnDemand],
        favorites: Set<String>,
        started: Set<String>,
        now: Date
    ) -> [VideoOnDemand] {
        var newest: [String: VideoOnDemand] = [:]
        for video in videos where favorites.contains(video.userID) && !started.contains(video.id) {
            guard video.type == "archive" || video.type == "highlight" else { continue }
            guard now.timeIntervalSince(video.publishedAt) < freshWindow, video.publishedAt <= now.addingTimeInterval(60) else { continue }
            if let kept = newest[video.userID], kept.publishedAt >= video.publishedAt { continue }
            newest[video.userID] = video
        }
        return newest.values
            .sorted { lhs, rhs in lhs.publishedAt == rhs.publishedAt ? lhs.id < rhs.id : lhs.publishedAt > rhs.publishedAt }
            .prefix(freshLimit)
            .map { $0 }
    }

    private static func match(_ query: String, _ clip: Clip) -> SearchMatch {
        [clip.title, clip.broadcasterName, clip.creatorName].map { SearchText.match(query, in: $0) }.max() ?? .none
    }

    private static func precedes(_ lhs: SavedClip, _ rhs: SavedClip, order: SavedClipOrder) -> Bool {
        switch order {
        case .recentlySaved:
            if lhs.savedAt != rhs.savedAt { return lhs.savedAt > rhs.savedAt }
        case .mostViewed:
            if lhs.clip.viewCount != rhs.clip.viewCount { return lhs.clip.viewCount > rhs.clip.viewCount }
        case .newest:
            if lhs.clip.createdAt != rhs.clip.createdAt { return lhs.clip.createdAt > rhs.clip.createdAt }
        case .longest:
            if lhs.clip.duration != rhs.clip.duration { return lhs.clip.duration > rhs.clip.duration }
        }
        if lhs.savedAt != rhs.savedAt { return lhs.savedAt > rhs.savedAt }
        return lhs.id < rhs.id
    }
}
