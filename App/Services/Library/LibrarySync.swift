import Foundation
import Combine
import EmbrCore
import MidgarCore

/// Keeps the Library the same on every device of the person's Apple Account through iCloud key-value storage: a clip
/// saved on the iPhone is in the iPad's Library, and a broadcast left part way through on one continues on the other.
/// Only ids, times and positions travel (``SavedLedger``, ``ProgressLedger``); a device looks up on Twitch, a hundred
/// at a time, whatever it has not seen. Without iCloud the ledgers stay on the device and nothing else changes.
@MainActor
final class LibrarySync {
    static let shared = LibrarySync()

    private let library: LibraryStore
    private let cloud: NSUbiquitousKeyValueStore
    private let defaults: UserDefaults
    private let api: any TwitchAPIProviding
    private var clipLedger: SavedLedger
    private var videoLedger: SavedLedger
    private var progressLedger: ProgressLedger
    private var appliedClips: [String: Date] = [:]
    private var appliedVideos: [String: Date] = [:]
    private var appliedProgress: [String: Date] = [:]
    private var applying = false
    private var started = false
    private var lookingUp: Set<String> = []
    /// Ids Twitch did not return this session: deleted clips and expired broadcasts, asked for once per launch.
    private var missing: Set<String> = []
    private var cancellables = Set<AnyCancellable>()

    private enum Key {
        static let clips = "library.clips.v1"
        static let videos = "library.videos.v1"
        static let progress = "library.progress.v1"
    }

    init(
        library: LibraryStore = .shared,
        cloud: NSUbiquitousKeyValueStore = .default,
        defaults: UserDefaults = .standard,
        api: any TwitchAPIProviding = TwitchAPIClient.shared
    ) {
        self.library = library
        self.cloud = cloud
        self.defaults = defaults
        self.api = api
        clipLedger = Self.decode(SavedLedger.self, defaults.data(forKey: Key.clips)) ?? SavedLedger()
        videoLedger = Self.decode(SavedLedger.self, defaults.data(forKey: Key.videos)) ?? SavedLedger()
        progressLedger = Self.decode(ProgressLedger.self, defaults.data(forKey: Key.progress)) ?? ProgressLedger()
    }

    /// Starts syncing. A test host or a demo capture keeps its invented Library out of iCloud.
    func start() {
        guard !started, EmbrMidgar.reachesMidgarServices else { return }
        started = true
        Task { [weak self] in
            guard let self else { return }
            await self.library.load()
            self.adoptLocalLibrary()
            self.mergeCloud()
            self.library.changes
                .sink { [weak self] in self?.recordLocalChange() }
                .store(in: &self.cancellables)
            NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: self.cloud)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.mergeCloud() } }
                .store(in: &self.cancellables)
            self.cloud.synchronize()
        }
    }

    /// Records what this device kept before sync knew of it, unless a later removal from another device says
    /// otherwise.
    private func adoptLocalLibrary() {
        guard !library.isPosed else { return }
        for item in library.clips { clipLedger.save(item.id, at: item.savedAt) }
        for item in library.videos { videoLedger.save(item.id, at: item.savedAt) }
        for entry in library.progress.values { progressLedger.record(entry.id, position: entry.position, at: entry.updatedAt) }
        snapshotApplied()
    }

    private func recordLocalChange() {
        guard !library.isPosed, !applying else { return }
        let now = Date()
        let clips = Dictionary(library.clips.map { ($0.id, $0.savedAt) }, uniquingKeysWith: { lhs, _ in lhs })
        let videos = Dictionary(library.videos.map { ($0.id, $0.savedAt) }, uniquingKeysWith: { lhs, _ in lhs })
        clipLedger.record(from: Set(appliedClips.keys), to: clips, at: now)
        videoLedger.record(from: Set(appliedVideos.keys), to: videos, at: now)
        for entry in library.progress.values where appliedProgress[entry.id] != entry.updatedAt {
            progressLedger.record(entry.id, position: entry.position, at: entry.updatedAt)
        }
        for id in appliedProgress.keys where library.progress[id] == nil {
            progressLedger.record(id, position: nil, at: now)
        }
        snapshotApplied()
        persist(pushing: true)
    }

    private func mergeCloud() {
        guard !library.isPosed else { return }
        let now = Date()
        let remoteClips = Self.decode(SavedLedger.self, cloud.data(forKey: Key.clips))
        let remoteVideos = Self.decode(SavedLedger.self, cloud.data(forKey: Key.videos))
        let remoteProgress = Self.decode(ProgressLedger.self, cloud.data(forKey: Key.progress))
        clipLedger = (remoteClips.map { clipLedger.merged(with: $0) } ?? clipLedger).pruned(now: now)
        videoLedger = (remoteVideos.map { videoLedger.merged(with: $0) } ?? videoLedger).pruned(now: now)
        progressLedger = (remoteProgress.map { progressLedger.merged(with: $0) } ?? progressLedger).pruned(now: now)
        apply()
        persist(pushing: remoteClips != clipLedger || remoteVideos != videoLedger || remoteProgress != progressLedger)
    }

    /// Brings the Library in line with the ledgers without recording the changes as new local edits, and looks up on
    /// Twitch what another device saved.
    private func apply() {
        applying = true
        defer {
            applying = false
            snapshotApplied()
        }
        for item in library.clips where !clipLedger.contains(item.id) { library.removeClip(id: item.id) }
        for item in library.videos where !videoLedger.contains(item.id) { library.removeVideo(id: item.id) }
        var progressToFetch: [String] = []
        var adopted: [VideoProgress] = []
        for (id, entry) in progressLedger.entries {
            let local = library.progress[id]
            guard (local?.updatedAt ?? .distantPast) < entry.at else { continue }
            guard let position = entry.position else {
                if local != nil { library.clearProgress(videoID: id) }
                continue
            }
            if let video = local?.video ?? library.videos.first(where: { $0.id == id })?.video {
                adopted.append(VideoProgress(video: video, position: position, updatedAt: entry.at))
            } else if VideoResume.isInProgress(position: position, duration: 0) {
                progressToFetch.append(id)
            }
        }
        library.adopt(progress: adopted)
        let clipsToFetch = clipLedger.saved.keys.filter { !library.isSaved(clipID: $0) }
        let videosToFetch = videoLedger.saved.keys.filter { !library.isSaved(videoID: $0) }
        lookUp(clips: Array(clipsToFetch), videos: Array(Set(videosToFetch).union(progressToFetch)))
    }

    private func lookUp(clips clipIDs: [String], videos videoIDs: [String]) {
        let clips = clipIDs.filter { !lookingUp.contains($0) && !missing.contains($0) }
        let videos = videoIDs.filter { !lookingUp.contains($0) && !missing.contains($0) }
        guard !clips.isEmpty || !videos.isEmpty else { return }
        lookingUp.formUnion(clips)
        lookingUp.formUnion(videos)
        let api = api
        Task { [weak self] in
            let foundClips = await Self.fetch(clips) { try await api.clips(ids: $0) }
            let foundVideos = await Self.fetch(videos) { try await api.videos(ids: $0) }
            self?.adopt(foundClips, foundVideos, asked: (clips, videos))
        }
    }

    private func adopt(_ clips: [Clip]?, _ videos: [VideoOnDemand]?, asked: (clips: [String], videos: [String])) {
        lookingUp.subtract(asked.clips)
        lookingUp.subtract(asked.videos)
        applying = true
        defer {
            applying = false
            snapshotApplied()
        }
        if let clips {
            let found = Set(clips.map(\.id))
            missing.formUnion(asked.clips.filter { !found.contains($0) })
            library.save(clips: clips.compactMap { clip in clipLedger.saved[clip.id].map { SavedClip(clip: clip, savedAt: $0) } })
        }
        if let videos {
            let found = Set(videos.map(\.id))
            missing.formUnion(asked.videos.filter { !found.contains($0) })
            library.save(videos: videos.compactMap { video in videoLedger.saved[video.id].map { SavedVideo(video: video, savedAt: $0) } })
            library.adopt(progress: videos.compactMap { video in
                guard let entry = progressLedger.entries[video.id], let position = entry.position else { return nil }
                return VideoProgress(video: video, position: position, updatedAt: entry.at)
            })
        }
        let count = (clips?.count ?? 0) + (videos?.count ?? 0)
        if count > 0 {
            MidgarLog.info("library sync: looked up \(clips?.count ?? 0) clips and \(videos?.count ?? 0) videos saved on another device", category: .persistence)
        }
    }

    /// Asks Twitch for `ids` a hundred at a time; nil when a request failed, so nothing is marked missing for it.
    private nonisolated static func fetch<Item: Sendable>(
        _ ids: [String],
        _ request: @Sendable ([String]) async throws -> [Item]
    ) async -> [Item]? {
        guard !ids.isEmpty else { return [] }
        var found: [Item] = []
        var start = 0
        while start < ids.count {
            let end = min(start + HelixRequestFactory.lookupLimit, ids.count)
            do {
                found += try await request(Array(ids[start..<end]))
            } catch {
                MidgarLog.notice("library sync lookup failed: \(error)", category: .persistence)
                return nil
            }
            start = end
        }
        return found
    }

    private func snapshotApplied() {
        appliedClips = Dictionary(library.clips.map { ($0.id, $0.savedAt) }, uniquingKeysWith: { lhs, _ in lhs })
        appliedVideos = Dictionary(library.videos.map { ($0.id, $0.savedAt) }, uniquingKeysWith: { lhs, _ in lhs })
        appliedProgress = library.progress.mapValues(\.updatedAt)
    }

    private func persist(pushing: Bool) {
        let ledgers: [(String, Data?)] = [
            (Key.clips, try? JSONEncoder().encode(clipLedger)),
            (Key.videos, try? JSONEncoder().encode(videoLedger)),
            (Key.progress, try? JSONEncoder().encode(progressLedger)),
        ]
        for (key, data) in ledgers {
            guard let data else { continue }
            defaults.set(data, forKey: key)
            guard pushing else { continue }
            guard data.count <= SavedLedger.cloudBudget else {
                MidgarLog.notice("library sync: \(key) is \(data.count) bytes, kept on this device only", category: .persistence)
                continue
            }
            if cloud.data(forKey: key) != data { cloud.set(data, forKey: key) }
        }
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, _ data: Data?) -> Value? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
