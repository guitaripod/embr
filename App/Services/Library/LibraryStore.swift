import Foundation
import Combine
import EmbrCore
import MidgarCore

/// What the viewer keeps in Embr's Library: saved clips, past broadcasts kept to watch later, and how far into each
/// past broadcast they got. Kept on this device in GRDB and across their devices by ``LibrarySync``; like Favorites it
/// needs no Twitch account and survives signing out.
@MainActor
final class LibraryStore {
    static let shared = LibraryStore()

    /// Sent after every change, once the lists below hold it.
    let changes = PassthroughSubject<Void, Never>()

    private(set) var clips: [SavedClip] = []
    private(set) var videos: [SavedVideo] = []
    private(set) var progress: [String: VideoProgress] = [:]
    private(set) var isLoaded = false
    /// True once a capture has posed an invented Library: it stays on this screen and never reaches iCloud or the
    /// database.
    private(set) var isPosed = false

    private var clipIDs: Set<String> = []
    private var videoIDs: Set<String> = []
    private var unsavedProgress: [String: VideoProgress] = [:]
    private var lastProgressFlush = Date.distantPast
    private var writeChain: Task<Void, Never>?
    private let database: DatabaseManager

    /// How often a playing video's position reaches the database; the newest is always kept in memory.
    static let progressWriteInterval: TimeInterval = 15

    init(database: DatabaseManager = .shared) {
        self.database = database
    }

    func load() async {
        guard !isLoaded else { return }
        async let storedClips = database.savedClips()
        async let storedVideos = database.savedVideos()
        async let storedProgress = database.videoProgress()
        let (loadedClips, loadedVideos, loadedProgress) = await (storedClips, storedVideos, storedProgress)
        guard !isLoaded else { return }
        isLoaded = true
        let newClips = clips.filter { !Set(loadedClips.map(\.id)).contains($0.id) }
        let newVideos = videos.filter { !Set(loadedVideos.map(\.id)).contains($0.id) }
        clips = Self.sorted(newClips + loadedClips)
        videos = Self.sorted(newVideos + loadedVideos)
        var merged = Dictionary(loadedProgress.map { ($0.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        for (id, entry) in progress where (merged[id]?.updatedAt ?? .distantPast) < entry.updatedAt {
            merged[id] = entry
        }
        progress = merged
        reindex()
        await database.pruneProgress(olderThan: Date().addingTimeInterval(-LibraryShelf.continueMemory))
        MidgarLog.info("library loaded: \(clips.count) clips, \(videos.count) videos, \(progress.count) in progress", category: .persistence)
        changes.send()
    }

    func reset() {
        isLoaded = false
        isPosed = false
        clips = []
        videos = []
        progress = [:]
        unsavedProgress = [:]
        reindex()
        changes.send()
    }

    func isSaved(clipID: String) -> Bool { clipIDs.contains(clipID) }

    func isSaved(videoID: String) -> Bool { videoIDs.contains(videoID) }

    /// Saves the clip, or takes it out of the Library when it is there; true when it is saved now.
    @discardableResult
    func toggle(_ clip: Clip) -> Bool {
        if isSaved(clipID: clip.id) {
            removeClip(id: clip.id)
            return false
        }
        save(clip)
        return true
    }

    /// Keeps the video to watch later, or lets it go; true when it is kept now.
    @discardableResult
    func toggle(_ video: VideoOnDemand) -> Bool {
        if isSaved(videoID: video.id) {
            removeVideo(id: video.id)
            return false
        }
        save(video)
        return true
    }

    func save(_ clip: Clip, at date: Date = Date()) {
        save(clips: [SavedClip(clip: clip, savedAt: date)])
    }

    /// Saves several clips at once, as a sync from another device brings them.
    func save(clips incoming: [SavedClip]) {
        let fresh = incoming.filter { !clipIDs.contains($0.id) }
        guard !fresh.isEmpty else { return }
        clips = Self.sorted(fresh + clips)
        reindex()
        persist { await $0.saveClips(fresh) }
        if fresh.count == 1, let first = fresh.first {
            MidgarLog.info("library saved clip \(first.id) from \(first.clip.broadcasterName)", category: .persistence)
        } else {
            MidgarLog.info("library saved \(fresh.count) clips", category: .persistence)
        }
        changes.send()
    }

    func removeClip(id: String) {
        guard isSaved(clipID: id) else { return }
        clips.removeAll { $0.id == id }
        reindex()
        persist { await $0.removeSavedClip(id: id) }
        MidgarLog.info("library removed clip \(id)", category: .persistence)
        changes.send()
    }

    func save(_ video: VideoOnDemand, at date: Date = Date()) {
        save(videos: [SavedVideo(video: video, savedAt: date)])
    }

    func save(videos incoming: [SavedVideo]) {
        let fresh = incoming.filter { !videoIDs.contains($0.id) }
        guard !fresh.isEmpty else { return }
        videos = Self.sorted(fresh + videos)
        reindex()
        persist { await $0.saveVideos(fresh) }
        MidgarLog.info("library kept \(fresh.count) video(s) to watch later", category: .persistence)
        changes.send()
    }

    func removeVideo(id: String) {
        guard isSaved(videoID: id) else { return }
        videos.removeAll { $0.id == id }
        reindex()
        persist { await $0.removeSavedVideo(id: id) }
        MidgarLog.info("library let go of video \(id)", category: .persistence)
        changes.send()
    }

    /// Where to start `videoID`, or nil to start it from the beginning.
    func resumePosition(for video: VideoOnDemand) -> TimeInterval? {
        VideoResume.startPosition(saved: progress[video.id]?.position, duration: TimeInterval(video.durationSeconds))
    }

    /// Notes how far into `video` the viewer is. The position is kept in memory at once and written every
    /// ``progressWriteInterval`` seconds of playback, and at once when `flush` is set, as the page closes.
    func recordProgress(_ video: VideoOnDemand, position: TimeInterval, at date: Date = Date(), flush: Bool = false) {
        guard position.isFinite, position >= 0 else { return }
        let entry = VideoProgress(video: video, position: position, updatedAt: date)
        let previous = progress[video.id]
        let wasListed = previous.map { VideoResume.isInProgress(position: $0.position, duration: $0.duration) } ?? false
        progress[video.id] = entry
        unsavedProgress[video.id] = entry
        if flush || previous == nil || date.timeIntervalSince(lastProgressFlush) >= Self.progressWriteInterval {
            lastProgressFlush = date
            flushProgress()
        }
        if wasListed != VideoResume.isInProgress(position: position, duration: entry.duration) || flush {
            changes.send()
        }
    }

    /// Takes in what another device wrote: the newer of the two positions stays.
    func adopt(progress incoming: [VideoProgress]) {
        var changed = false
        for entry in incoming where (progress[entry.id]?.updatedAt ?? .distantPast) < entry.updatedAt {
            progress[entry.id] = entry
            unsavedProgress[entry.id] = entry
            changed = true
        }
        guard changed else { return }
        flushProgress()
        changes.send()
    }

    /// Takes a video out of Continue Watching; it starts from the beginning next time.
    func clearProgress(videoID: String) {
        guard progress.removeValue(forKey: videoID) != nil else { return }
        unsavedProgress.removeValue(forKey: videoID)
        persist { await $0.removeProgress(id: videoID) }
        MidgarLog.info("library cleared progress of \(videoID)", category: .persistence)
        changes.send()
    }

    /// The videos to continue, the one watched last first.
    var continueWatching: [VideoProgress] {
        LibraryShelf.continueWatching(Array(progress.values), now: Date())
    }

    #if DEBUG
    /// Poses the Library for screenshots without writing to the device's real one.
    func seedForScreenshots(clips posedClips: [SavedClip], videos posedVideos: [SavedVideo], progress posedProgress: [VideoProgress]) {
        isLoaded = true
        isPosed = true
        clips = Self.sorted(posedClips)
        videos = Self.sorted(posedVideos)
        progress = Dictionary(posedProgress.map { ($0.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        reindex()
        changes.send()
    }
    #endif

    private func flushProgress() {
        let pending = Array(unsavedProgress.values)
        unsavedProgress = [:]
        guard !pending.isEmpty else { return }
        persist { await $0.saveProgress(pending) }
    }

    /// Runs a database write after the one before it, so a clip saved and let go in quick succession is not saved
    /// again by a write that arrived late.
    private func persist(_ body: @escaping @Sendable (DatabaseManager) async -> Void) {
        guard !isPosed else { return }
        let database = database
        let previous = writeChain
        writeChain = Task {
            await previous?.value
            await body(database)
        }
    }

    private func reindex() {
        clipIDs = Set(clips.map(\.id))
        videoIDs = Set(videos.map(\.id))
    }

    private static func sorted(_ items: [SavedClip]) -> [SavedClip] {
        items.sorted { lhs, rhs in lhs.savedAt == rhs.savedAt ? lhs.id < rhs.id : lhs.savedAt > rhs.savedAt }
    }

    private static func sorted(_ items: [SavedVideo]) -> [SavedVideo] {
        items.sorted { lhs, rhs in lhs.savedAt == rhs.savedAt ? lhs.id < rhs.id : lhs.savedAt > rhs.savedAt }
    }
}
