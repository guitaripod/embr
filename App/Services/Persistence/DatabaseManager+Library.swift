import Foundation
import GRDB
import EmbrCore

/// The Library's tables: saved clips, videos kept to watch later and how far into each video the viewer got.
extension DatabaseManager {
    static func registerLibrary(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v7") { db in
            try db.create(table: SavedClipRecord.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("savedAt", .datetime).notNull()
                t.column("clip", .text).notNull()
            }
            try db.create(table: SavedVideoRecord.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("savedAt", .datetime).notNull()
                t.column("video", .text).notNull()
            }
            try db.create(table: VideoProgressRecord.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("position", .double).notNull()
                t.column("updatedAt", .datetime).notNull()
                t.column("video", .text).notNull()
            }
            try db.create(indexOn: VideoProgressRecord.databaseTableName, columns: ["updatedAt"])
        }
    }

    func savedClips() async -> [SavedClip] {
        await read { db in
            try SavedClipRecord.order(SavedClipRecord.Columns.savedAt.desc).fetchAll(db).map(\.saved)
        } ?? []
    }

    func savedVideos() async -> [SavedVideo] {
        await read { db in
            try SavedVideoRecord.order(SavedVideoRecord.Columns.savedAt.desc).fetchAll(db).map(\.saved)
        } ?? []
    }

    func videoProgress() async -> [VideoProgress] {
        await read { db in
            try VideoProgressRecord.order(VideoProgressRecord.Columns.updatedAt.desc).fetchAll(db).map(\.progress)
        } ?? []
    }

    func saveClips(_ clips: [SavedClip]) async {
        await write { db in
            for clip in clips { try SavedClipRecord(clip).save(db) }
        }
    }

    func removeSavedClip(id: String) async {
        await write { db in
            _ = try SavedClipRecord.deleteOne(db, key: id)
        }
    }

    func saveVideos(_ videos: [SavedVideo]) async {
        await write { db in
            for video in videos { try SavedVideoRecord(video).save(db) }
        }
    }

    func removeSavedVideo(id: String) async {
        await write { db in
            _ = try SavedVideoRecord.deleteOne(db, key: id)
        }
    }

    func saveProgress(_ entries: [VideoProgress]) async {
        await write { db in
            for entry in entries { try VideoProgressRecord(entry).save(db) }
        }
    }

    func removeProgress(id: String) async {
        await write { db in
            _ = try VideoProgressRecord.deleteOne(db, key: id)
        }
    }

    /// Forgets progress older than Continue Watching keeps.
    func pruneProgress(olderThan date: Date) async {
        await write { db in
            try VideoProgressRecord.filter(VideoProgressRecord.Columns.updatedAt < date).deleteAll(db)
        }
    }
}
