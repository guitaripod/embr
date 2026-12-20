import Foundation
import GRDB
import EmbrCore
import MidgarCore

final class DatabaseManager: Sendable {
    static let shared = DatabaseManager()

    private let queue: DatabaseQueue
    private let recentEmoteCap = 48
    /// Above the clip pool's own cap, so a clip cannot fall out of the seen store while it is still
    /// in the pool and come back to the tape as if it had never been watched.
    private let clipSeenCap = 8_000

    init(queue: DatabaseQueue? = nil) {
        if let queue {
            self.queue = queue
        } else {
            self.queue = Self.openDefaultQueue()
        }
        do {
            try Self.migrator.migrate(self.queue)
        } catch {
            MidgarLog.error("database migration failed: \(error)", category: .persistence)
        }
    }

    private static func openDefaultQueue() -> DatabaseQueue {
        do {
            let support = try FileManager.default.url(
                for: persistentDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let url = support.appendingPathComponent("embr.sqlite")
            return try DatabaseQueue(path: url.path)
        } catch {
            MidgarLog.error("failed to open database, using in-memory: \(error)", category: .persistence)
            return try! DatabaseQueue()
        }
    }

    /// Where the database lives. tvOS keeps nothing but a few hundred kilobytes of defaults between launches, so the
    /// Apple TV stores it in Caches; the favorites in it are also in iCloud (`FavoritesSync`), which restores them if
    /// the system ever purges the file.
    private static var persistentDirectory: FileManager.SearchPathDirectory {
        #if os(tvOS)
        .cachesDirectory
        #else
        .applicationSupportDirectory
        #endif
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: JoinedChannelRecord.databaseTableName) { t in
                t.column("broadcasterID", .text).primaryKey()
                t.column("login", .text).notNull()
                t.column("displayName", .text).notNull()
                t.column("addedAt", .datetime).notNull()
            }
            try db.create(table: RecentEmoteRecord.databaseTableName) { t in
                t.column("name", .text).primaryKey()
                t.column("provider", .text).notNull()
                t.column("usedAt", .datetime).notNull()
            }
            try db.create(table: BlockedUserRecord.databaseTableName) { t in
                t.column("userID", .text).primaryKey()
                t.column("login", .text).notNull()
            }
            try db.create(table: CustomCommandRecord.databaseTableName) { t in
                t.column("trigger", .text).primaryKey()
                t.column("expansion", .text).notNull()
            }
            try db.create(table: AccountRecord.databaseTableName) { t in
                t.column("userID", .text).primaryKey()
                t.column("login", .text).notNull()
                t.column("displayName", .text).notNull()
            }
        }
        migrator.registerMigration("v2") { db in
            try db.create(table: ClipSeenRecord.databaseTableName) { t in
                t.column("clipID", .text).primaryKey()
                t.column("broadcasterID", .text).notNull()
                t.column("firstSeen", .datetime).notNull()
                t.column("watched", .double).notNull().defaults(to: 0)
                t.column("completed", .boolean).notNull().defaults(to: false)
            }
            try db.create(indexOn: ClipSeenRecord.databaseTableName, columns: ["firstSeen"])
            try db.create(table: ClipSweepRecord.databaseTableName) { t in
                t.column("broadcasterID", .text).primaryKey()
                t.column("sweptAt", .datetime).notNull()
            }
        }
        migrator.registerMigration("v3") { db in
            try db.create(table: ClipRecord.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("broadcasterID", .text).notNull()
                t.column("broadcasterName", .text).notNull()
                t.column("creatorName", .text).notNull()
                t.column("title", .text).notNull()
                t.column("gameID", .text).notNull().defaults(to: "")
                t.column("viewCount", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("thumbnailURL", .text)
                t.column("duration", .double).notNull()
                t.column("url", .text)
            }
            try db.create(indexOn: ClipRecord.databaseTableName, columns: ["createdAt"])
            try db.create(indexOn: ClipRecord.databaseTableName, columns: ["broadcasterID"])
            try db.alter(table: ClipSweepRecord.databaseTableName) { t in
                t.add(column: "sweptSince", .datetime)
            }
        }
        migrator.registerMigration("v4") { db in
            try db.create(table: ActivityRecord.databaseTableName) { t in
                t.column("id", .text).notNull()
                t.column("channelID", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("at", .datetime).notNull()
                t.column("userID", .text)
                t.column("userName", .text).notNull()
                t.column("userLogin", .text)
                t.column("amount", .integer).notNull()
                t.column("tier", .integer).notNull()
                t.column("isPrime", .boolean).notNull()
                t.column("message", .text).notNull()
                t.column("detail", .text).notNull()
                t.column("currency", .text).notNull()
                t.column("decimals", .integer).notNull()
                t.column("thanked", .boolean).notNull()
                t.primaryKey(["channelID", "id"])
            }
            try db.create(indexOn: ActivityRecord.databaseTableName, columns: ["channelID", "at"])
            try db.create(table: ActivityStreamRecord.databaseTableName) { t in
                t.column("channelID", .text).notNull()
                t.column("startedAt", .datetime).notNull()
                t.column("endedAt", .datetime)
                t.primaryKey(["channelID", "startedAt"])
            }
        }
        migrator.registerMigration("v5") { db in
            try db.create(table: LiveAlertRecord.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("kind", .text).notNull()
                t.column("channelID", .text).notNull()
                t.column("login", .text).notNull()
                t.column("name", .text).notNull()
                t.column("streamID", .text).notNull()
                t.column("title", .text).notNull()
                t.column("gameName", .text).notNull()
                t.column("previousGameName", .text).notNull()
                t.column("startedAt", .datetime).notNull()
                t.column("at", .datetime).notNull()
                t.column("viewerCount", .integer).notNull()
                t.column("thumbnailURLTemplate", .text).notNull()
                t.column("read", .boolean).notNull()
            }
            try db.create(indexOn: LiveAlertRecord.databaseTableName, columns: ["at"])
        }
        migrator.registerMigration("v6") { db in
            try db.alter(table: LiveAlertRecord.databaseTableName) { t in
                t.add(column: "extra", .text).notNull().defaults(to: "")
            }
            try db.create(table: WhisperRecord.databaseTableName) { t in
                t.column("id", .text).primaryKey()
                t.column("partnerID", .text).notNull()
                t.column("partnerLogin", .text).notNull()
                t.column("partnerName", .text).notNull()
                t.column("text", .text).notNull()
                t.column("at", .datetime).notNull()
                t.column("isOutgoing", .boolean).notNull()
            }
            try db.create(indexOn: WhisperRecord.databaseTableName, columns: ["at"])
        }
        registerLibrary(in: &migrator)
        return migrator
    }

    func favoriteChannels() async -> [JoinedChannelRecord] {
        await read { db in
            try JoinedChannelRecord
                .order(JoinedChannelRecord.Columns.addedAt.desc)
                .fetchAll(db)
        } ?? []
    }

    func addFavoriteChannel(_ record: JoinedChannelRecord) async {
        await write { db in
            try record.save(db)
        }
    }

    func removeFavoriteChannel(broadcasterID: String) async {
        await write { db in
            _ = try JoinedChannelRecord.deleteOne(db, key: broadcasterID)
        }
    }

    func recentEmotes() async -> [RecentEmoteRecord] {
        await read { db in
            try RecentEmoteRecord
                .order(RecentEmoteRecord.Columns.usedAt.desc)
                .limit(self.recentEmoteCap)
                .fetchAll(db)
        } ?? []
    }

    func bumpRecentEmote(name: String, provider: String) async {
        let record = RecentEmoteRecord(name: name, provider: provider, usedAt: Date())
        await write { db in
            try record.save(db)
            let keep = try RecentEmoteRecord
                .order(RecentEmoteRecord.Columns.usedAt.desc)
                .limit(self.recentEmoteCap)
                .fetchAll(db)
                .map(\.name)
            if !keep.isEmpty {
                try RecentEmoteRecord
                    .filter(!keep.contains(RecentEmoteRecord.Columns.name))
                    .deleteAll(db)
            }
        }
    }

    func setBlockedUser(userID: String, login: String) async {
        let record = BlockedUserRecord(userID: userID, login: login)
        await write { db in
            try record.save(db)
        }
    }

    func removeBlockedUser(userID: String) async {
        await write { db in
            _ = try BlockedUserRecord.deleteOne(db, key: userID)
        }
    }

    func isBlocked(userID: String) async -> Bool {
        await read { db in
            try BlockedUserRecord.exists(db, key: userID)
        } ?? false
    }

    func blockedUsers() async -> [BlockedUserRecord] {
        await read { db in
            try BlockedUserRecord.order(BlockedUserRecord.Columns.login).fetchAll(db)
        } ?? []
    }

    func customCommands() async -> [CustomCommandRecord] {
        await read { db in
            try CustomCommandRecord.order(CustomCommandRecord.Columns.trigger).fetchAll(db)
        } ?? []
    }

    func upsertCustomCommand(_ record: CustomCommandRecord) async {
        await write { db in
            try record.save(db)
        }
    }

    func deleteCustomCommand(trigger: String) async {
        await write { db in
            _ = try CustomCommandRecord.deleteOne(db, key: trigger)
        }
    }

    func clipSeenIDs() async -> Set<String> {
        await read { db in try Set(String.fetchAll(db, sql: "SELECT clipID FROM clipSeen")) } ?? []
    }

    func clipSeenRecord(_ clipID: String) async -> ClipSeenRecord? {
        await read { db in try ClipSeenRecord.fetchOne(db, key: clipID) } ?? nil
    }

    /// Records that a clip was shown, and how much of it was watched. A clip recorded again keeps
    /// when it was first shown and the most of it ever watched, so the report made when it leaves
    /// the screen and the one made when it first counted can land in either order. The store is
    /// trimmed to the newest `clipSeenCap` entries so it cannot grow forever.
    func recordClipSeen(clipID: String, broadcasterID: String, watched: Double, completed: Bool) async {
        let record = ClipSeenRecord(
            clipID: clipID, broadcasterID: broadcasterID, firstSeen: Date(), watched: watched, completed: completed)
        await write { [weak self] db in
            try db.execute(
                sql: """
                    INSERT INTO clipSeen (clipID, broadcasterID, firstSeen, watched, completed) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(clipID) DO UPDATE SET
                        watched = max(watched, excluded.watched),
                        completed = completed OR excluded.completed
                    """,
                arguments: [record.clipID, record.broadcasterID, record.firstSeen, record.watched, record.completed])
            guard let self else { return }
            let count = try ClipSeenRecord.fetchCount(db)
            guard count > self.clipSeenCap, count % 20 == 0 else { return }
            let keep = try ClipSeenRecord
                .order(ClipSeenRecord.Columns.firstSeen.desc)
                .limit(self.clipSeenCap)
                .fetchAll(db)
                .map(\.clipID)
            if !keep.isEmpty {
                try ClipSeenRecord.filter(!keep.contains(ClipSeenRecord.Columns.clipID)).deleteAll(db)
            }
        }
    }

    /// The channels of the last `limit` clips shown, newest last, for the tape's fairness rule.
    func recentlyShownBroadcasters(limit: Int) async -> [String] {
        await read { db in
            try ClipSeenRecord
                .order(ClipSeenRecord.Columns.firstSeen.desc)
                .limit(limit)
                .fetchAll(db)
                .reversed()
                .map(\.broadcasterID)
        } ?? []
    }

    func clipSweepDates() async -> [String: Date] {
        await read { db in
            let records = try ClipSweepRecord.fetchAll(db)
            return Dictionary(uniqueKeysWithValues: records.map { ($0.broadcasterID, $0.sweptAt) })
        } ?? [:]
    }

    /// How far back each channel's last sweep asked, for the channels whose sweep recorded it. A
    /// broadcaster missing here was swept only by a build that kept no window, so the pool cannot
    /// tell which of its older clips that sweep already covered.
    func clipSweepWindows() async -> [String: Date] {
        await read { db in
            let records = try ClipSweepRecord.fetchAll(db)
            return records.reduce(into: [String: Date]()) { windows, record in
                guard let sweptSince = record.sweptSince else { return }
                windows[record.broadcasterID] = sweptSince
            }
        } ?? [:]
    }

    /// Records that a channel was just asked for clips and the oldest clip creation date the ask
    /// covered, keeping the deepest reach the channel has ever had: a narrow sweep after a wide one
    /// must not make the wide order pay for the same clips again. `since` defaults to now, which marks
    /// no coverage: a caller that does not say how far back it looked cannot count older clips as
    /// fetched.
    func recordClipSweep(broadcasterIDs: [String], since: Date = Date()) async {
        let now = Date()
        await write { db in
            for id in broadcasterIDs {
                guard var record = try ClipSweepRecord.fetchOne(db, key: id) else {
                    try ClipSweepRecord(broadcasterID: id, sweptAt: now, sweptSince: since).save(db)
                    continue
                }
                record.sweptAt = now
                record.sweptSince = min(record.sweptSince ?? .distantFuture, since)
                try record.save(db)
            }
        }
    }

    /// Stores fetched clips, replacing any row of the same id, in one write so a sweep either lands
    /// whole or not at all.
    func saveClips(_ clips: [Clip]) async {
        let records = clips.map(ClipRecord.init(clip:))
        await write { db in
            for record in records {
                try record.save(db)
            }
        }
    }

    /// The clips already fetched, newest creation first, cut at `since` so the pool carries nothing
    /// outside the widest window a mode asks for, and at `limit` so it stays bounded.
    func clipPool(since: Date, limit: Int = 6_000) async -> [Clip] {
        await read { db in
            try ClipRecord
                .filter(ClipRecord.Columns.createdAt >= since)
                .order(ClipRecord.Columns.createdAt.desc)
                .limit(limit)
                .fetchAll(db)
                .map(\.clip)
        } ?? []
    }

    /// Drops clips created before `olderThan`, then the oldest of what remains beyond `keepingAtMost`,
    /// in one write so the pool is never left half-pruned.
    func pruneClips(olderThan: Date, keepingAtMost: Int) async {
        await write { db in
            try ClipRecord.filter(ClipRecord.Columns.createdAt < olderThan).deleteAll(db)
            let keep = try ClipRecord
                .order(ClipRecord.Columns.createdAt.desc)
                .limit(max(0, keepingAtMost))
                .fetchAll(db)
                .map(\.id)
            if keep.isEmpty {
                try ClipRecord.deleteAll(db)
            } else {
                try ClipRecord.filter(!keep.contains(ClipRecord.Columns.id)).deleteAll(db)
            }
        }
    }

    /// The "start over" reset: the tape's history, the sweep calendar and the stored pool all go, so
    /// the next launch begins as a first launch.
    func clearClipSeen() async {
        await write { db in
            try ClipSeenRecord.deleteAll(db)
            try ClipSweepRecord.deleteAll(db)
            try ClipRecord.deleteAll(db)
        }
    }

    /// A channel's kept activity and streams since `since`, oldest first.
    func activity(channelID: String, since: Date) async -> (entries: [ActivityEntry], streams: [ActivityStream]) {
        await read { db in
            let entries = try ActivityRecord
                .filter(ActivityRecord.Columns.channelID == channelID && ActivityRecord.Columns.at >= since)
                .order(ActivityRecord.Columns.at)
                .fetchAll(db)
                .map(\.entry)
            let streams = try ActivityStreamRecord
                .filter(ActivityStreamRecord.Columns.channelID == channelID && (ActivityStreamRecord.Columns.endedAt == nil || ActivityStreamRecord.Columns.endedAt >= since))
                .order(ActivityStreamRecord.Columns.startedAt)
                .fetchAll(db)
                .map(\.stream)
            return (entries, streams)
        } ?? ([], [])
    }

    /// Keeps entries not kept yet; one already kept keeps its thanks.
    func addActivity(_ entries: [ActivityEntry]) async {
        let records = entries.map(ActivityRecord.init(entry:))
        await write { db in
            for record in records {
                try record.insert(db, onConflict: .ignore)
            }
        }
    }

    func setActivityThanked(channelID: String, ids: [String], thanked: Bool) async {
        await write { db in
            try ActivityRecord
                .filter(ActivityRecord.Columns.channelID == channelID && ids.contains(ActivityRecord.Columns.id))
                .updateAll(db, ActivityRecord.Columns.thanked.set(to: thanked))
        }
    }

    func saveActivityStream(channelID: String, stream: ActivityStream) async {
        let record = ActivityStreamRecord(channelID: channelID, startedAt: stream.startedAt, endedAt: stream.endedAt)
        await write { db in
            try record.save(db)
        }
    }

    /// Drops every channel's activity older than `olderThan`.
    func pruneActivity(olderThan: Date) async {
        await write { db in
            try ActivityRecord.filter(ActivityRecord.Columns.at < olderThan).deleteAll(db)
            try ActivityStreamRecord.filter(ActivityStreamRecord.Columns.endedAt != nil && ActivityStreamRecord.Columns.endedAt < olderThan).deleteAll(db)
        }
    }

    func saveAccount(_ record: AccountRecord) async {
        await write { db in
            try AccountRecord.deleteAll(db)
            try record.save(db)
        }
    }

    func loadAccount() async -> AccountRecord? {
        await read { db in
            try AccountRecord.fetchOne(db)
        } ?? nil
    }

    /// Clears what belongs to the signed-in Twitch account. Favorites are deliberately kept:
    /// they are starred on this device, work without an account, and must survive a logout.
    func liveAlerts() async -> [(alert: LiveAlert, read: Bool)] {
        await read { db in
            try LiveAlertRecord.order(LiveAlertRecord.Columns.at.desc).limit(LiveAlertInbox.limit).fetchAll(db).map { ($0.alert, $0.read) }
        } ?? []
    }

    /// Adds what a look found and drops what is past the inbox's two weeks.
    func addLiveAlerts(_ alerts: [LiveAlert], now: Date) async {
        let records = alerts.map { LiveAlertRecord(alert: $0, read: false) }
        await write { db in
            for record in records {
                try record.insert(db, onConflict: .ignore)
            }
            try LiveAlertRecord.filter(LiveAlertRecord.Columns.at < now.addingTimeInterval(-LiveAlertInbox.keep)).deleteAll(db)
        }
    }

    func whispers() async -> [Whisper] {
        await read { db in
            try WhisperRecord.order(WhisperRecord.Columns.at.desc).limit(WhisperRecord.limit).fetchAll(db).reversed().map(\.whisper)
        } ?? []
    }

    func addWhisper(_ whisper: Whisper) async {
        let record = WhisperRecord(whisper)
        await write { db in
            try record.insert(db, onConflict: .ignore)
            try WhisperRecord.filter(WhisperRecord.Columns.at < whisper.at.addingTimeInterval(-WhisperRecord.keep)).deleteAll(db)
        }
    }

    func markLiveAlertsRead() async {
        await write { db in
            try LiveAlertRecord.filter(LiveAlertRecord.Columns.read == false).updateAll(db, LiveAlertRecord.Columns.read.set(to: true))
        }
    }

    func deleteLiveAlerts(ids: [String]) async {
        await write { db in
            try LiveAlertRecord.filter(ids.contains(LiveAlertRecord.Columns.id)).deleteAll(db)
        }
    }

    func wipePersonalData() async {
        await write { db in
            try AccountRecord.deleteAll(db)
            try BlockedUserRecord.deleteAll(db)
            try RecentEmoteRecord.deleteAll(db)
            try ClipSeenRecord.deleteAll(db)
            try ClipSweepRecord.deleteAll(db)
            try ClipRecord.deleteAll(db)
            try ActivityRecord.deleteAll(db)
            try ActivityStreamRecord.deleteAll(db)
            try LiveAlertRecord.deleteAll(db)
            try WhisperRecord.deleteAll(db)
        }
    }

    /// Empties every table, favorites and custom commands included. The schema and migration
    /// history stay, so the next launch opens a fresh, fully migrated store.
    func eraseAllData() async {
        await write { db in
            let tables = try String.fetchAll(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%'"
            )
            for table in tables {
                try db.execute(sql: "DELETE FROM \(table.quotedDatabaseIdentifier)")
            }
        }
    }

    func clearAccount() async {
        await write { db in
            try AccountRecord.deleteAll(db)
        }
    }

    @discardableResult
    func write<T: Sendable>(_ body: @Sendable @escaping (Database) throws -> T) async -> T? {
        do {
            return try await queue.write(body)
        } catch {
            MidgarLog.error("database write failed: \(error)", category: .persistence)
            return nil
        }
    }

    func read<T: Sendable>(_ body: @Sendable @escaping (Database) throws -> T) async -> T? {
        do {
            return try await queue.read(body)
        } catch {
            MidgarLog.error("database read failed: \(error)", category: .persistence)
            return nil
        }
    }
}
