import Foundation
import GRDB
import EmbrCore

/// A clip kept in the Library. The clip is stored whole, as Twitch reported it, so the Library opens without asking
/// Twitch again.
nonisolated struct SavedClipRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var id: String
    var savedAt: Date
    var clip: Clip

    static let databaseTableName = "savedClip"

    enum Columns {
        static let id = Column("id")
        static let savedAt = Column("savedAt")
    }

    init(_ saved: SavedClip) {
        id = saved.clip.id
        savedAt = saved.savedAt
        clip = saved.clip
    }

    var saved: SavedClip { SavedClip(clip: clip, savedAt: savedAt) }
}

/// A past broadcast kept to watch later.
nonisolated struct SavedVideoRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var id: String
    var savedAt: Date
    var video: VideoOnDemand

    static let databaseTableName = "savedVideo"

    enum Columns {
        static let id = Column("id")
        static let savedAt = Column("savedAt")
    }

    init(_ saved: SavedVideo) {
        id = saved.video.id
        savedAt = saved.savedAt
        video = saved.video
    }

    var saved: SavedVideo { SavedVideo(video: video, savedAt: savedAt) }
}

/// How far into a past broadcast the viewer got, with the video, so Continue Watching can show it.
nonisolated struct VideoProgressRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var id: String
    var position: Double
    var updatedAt: Date
    var video: VideoOnDemand

    static let databaseTableName = "videoProgress"

    enum Columns {
        static let id = Column("id")
        static let updatedAt = Column("updatedAt")
    }

    init(_ progress: VideoProgress) {
        id = progress.video.id
        position = progress.position
        updatedAt = progress.updatedAt
        video = progress.video
    }

    var progress: VideoProgress { VideoProgress(video: video, position: position, updatedAt: updatedAt) }
}
