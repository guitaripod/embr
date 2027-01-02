import AVFoundation
import os
import EmbrCore
import MidgarCore

/// The hearth as a soundboard: touching a favorite plays a few seconds of the streamer's own voice, cut from one of
/// their most watched clips at random, never the same clip twice running. Up to three play at once, a fourth cuts off
/// the oldest, and touching a favorite that is still talking starts it on another bite.
///
/// Each channel's clip list is asked of Twitch once and kept in memory for as long as the page lives, at most one per
/// favorite; the clips' video links come from ``ClipSourceCache``. Nothing is written to disk. The video track is
/// turned off so only the sound is decoded, and a bite that has not started within a few seconds is dropped, since the
/// moment it belonged to has passed.
@MainActor
final class HearthSoundboard {
    private struct Voice {
        let channelID: String
        let player: AVPlayer
        let task: Task<Void, Never>
    }

    private let clips: @Sendable (String) async throws -> [Clip]
    private let sources: ClipSourceCache
    private var lists: [String: [Clip]] = [:]
    private var listTasks: [String: Task<[Clip], Never>] = [:]
    private var lastClip: [String: String] = [:]
    private var voices: [Voice] = []

    static let mostVoices = 3
    static let biteLength = 3.2
    static let shortestClip = 2.0
    static let startDeadline: Duration = .seconds(4)
    static let fadeIn = 0.06
    static let fadeOut = 0.35

    init(
        clips: @escaping @Sendable (String) async throws -> [Clip] = { id in
            try await AppContainer.shared.api.clips(broadcasterID: id, after: nil, first: 20).items
        },
        sources: ClipSourceCache = .shared
    ) {
        self.clips = clips
        self.sources = sources
    }

    isolated deinit {
        voices.forEach { stop($0) }
        listTasks.values.forEach { $0.cancel() }
    }

    /// Loads the media stack once per launch off the main thread, two seconds after the hearth starts so it stays out
    /// of the launch, and the first bite does not hold a frame while AVFoundation starts up (61 ms on an iPhone XS
    /// when it was done on the first touch).
    nonisolated static func prepare() {
        guard preparing.withLock({ done in
            defer { done = true }
            return !done
        }) else { return }
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(2))
            let item = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))
            let player = AVPlayer(playerItem: item)
            player.replaceCurrentItem(with: nil)
            _ = AVAudioSession.sharedInstance().category
        }
    }

    private nonisolated static let preparing = OSAllocatedUnfairLock(initialState: false)

    /// Starts fetching a channel's clips the moment a finger lands on it, so the bite is ready when it lifts.
    func warm(_ channelID: String) {
        guard lists[channelID] == nil, listTasks[channelID] == nil else { return }
        _ = list(for: channelID)
    }

    /// Forgets the clips of channels that are no longer favorites.
    func keep(only channelIDs: Set<String>) {
        lists = lists.filter { channelIDs.contains($0.key) }
        lastClip = lastClip.filter { channelIDs.contains($0.key) }
        for (id, task) in listTasks where !channelIDs.contains(id) {
            task.cancel()
            listTasks[id] = nil
        }
    }

    /// Plays a bite of `channelID`'s voice, cutting off what it was already saying. Nothing is heard while a TV plays a
    /// stream, which the voice would talk over.
    func play(_ channelID: String, name: String) {
        guard PlaybackSession.shared.onTV == nil else { return }
        voices.filter { $0.channelID == channelID }.forEach { stop($0) }
        voices.removeAll { $0.channelID == channelID }
        while voices.count >= Self.mostVoices {
            stop(voices.removeFirst())
        }
        let player = AVPlayer()
        player.volume = 0
        player.automaticallyWaitsToMinimizeStalling = false
        let task = Task { [weak self] in
            await self?.speak(channelID, name: name, through: player)
            self?.voices.removeAll { $0.player === player }
        }
        voices.append(Voice(channelID: channelID, player: player, task: task))
    }

    func stopAll() {
        voices.forEach { stop($0) }
        voices.removeAll()
    }

    private func stop(_ voice: Voice) {
        voice.task.cancel()
        voice.player.pause()
        voice.player.replaceCurrentItem(with: nil)
    }

    private func speak(_ channelID: String, name: String, through player: AVPlayer) async {
        let available = await list(for: channelID).value
        guard !Task.isCancelled else { return }
        guard let clip = pick(from: available, channelID: channelID) else {
            MidgarLog.info("Favorites soundboard: \(name) has no clips to play", category: .playback)
            return
        }
        lastClip[channelID] = clip.id
        guard let url = await sources.url(for: clip), !Task.isCancelled else { return }
        let length = min(Self.biteLength, clip.duration)
        let start = Self.start(in: clip.duration, length: length)
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = length + 1
        player.replaceCurrentItem(with: item)
        guard await ready(item), !Task.isCancelled else {
            if !Task.isCancelled { MidgarLog.notice("Favorites soundboard: \(name)'s clip \(clip.id) did not load in time", category: .playback) }
            return
        }
        for track in item.tracks where track.assetTrack?.mediaType == .video {
            track.isEnabled = false
        }
        Self.openAudio()
        await player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.2, preferredTimescale: 600))
        guard !Task.isCancelled else { return }
        player.play()
        MidgarLog.info("Favorites soundboard: \(name), \(String(format: "%.1f", length)) s from \(String(format: "%.1f", start)) s of clip \(clip.id)", category: .playback)
        await fade(player, to: 1, over: Self.fadeIn)
        let end = start + length - Self.fadeOut
        while !Task.isCancelled, player.currentTime().seconds < end, item.status != .failed {
            try? await Task.sleep(for: .milliseconds(40))
        }
        await fade(player, to: 0, over: Self.fadeOut)
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    /// A random clip long enough to cut a bite from, never the one this channel played last unless it has only one.
    private func pick(from clips: [Clip], channelID: String) -> Clip? {
        let usable = clips.filter { $0.duration >= Self.shortestClip }
        let fresh = usable.filter { $0.id != lastClip[channelID] }
        return (fresh.isEmpty ? usable : fresh).randomElement()
    }

    /// Where in a clip of `duration` seconds a bite of `length` starts: anywhere, but rarely in its first second,
    /// which is mostly the lead-in before whatever was worth clipping.
    nonisolated static func start(in duration: Double, length: Double) -> Double {
        let latest = max(duration - length, 0)
        let earliest = min(1, latest)
        return Double.random(in: earliest...latest)
    }

    private func list(for channelID: String) -> Task<[Clip], Never> {
        if let known = lists[channelID] { return Task { known } }
        if let running = listTasks[channelID] { return running }
        let clips = clips
        let task = Task<[Clip], Never> { [weak self] in
            let found: [Clip]
            do {
                found = try await clips(channelID)
            } catch {
                MidgarLog.notice("Favorites soundboard: clips for \(channelID) failed: \(error)", category: .playback)
                found = []
            }
            self?.listTasks[channelID] = nil
            if !found.isEmpty { self?.lists[channelID] = found }
            return found
        }
        listTasks[channelID] = task
        return task
    }

    private func ready(_ item: AVPlayerItem) async -> Bool {
        let deadline = ContinuousClock.now + Self.startDeadline
        while ContinuousClock.now < deadline {
            switch item.status {
            case .readyToPlay: return true
            case .failed: return false
            default: break
            }
            try? await Task.sleep(for: .milliseconds(30))
            if Task.isCancelled { return false }
        }
        return false
    }

    private func fade(_ player: AVPlayer, to volume: Float, over seconds: Double) async {
        let steps = max(Int(seconds / 0.02), 1)
        let from = player.volume
        for step in 1...steps {
            player.volume = from + (volume - from) * Float(step) / Float(steps)
            try? await Task.sleep(for: .milliseconds(20))
        }
        player.volume = volume
    }

    /// Lets the bite sound with the silent switch on and over other audio, as the clips and streams do: a soundboard
    /// is something the viewer asked to hear. A session a stream or a clip already set up for playback is left alone.
    private static func openAudio() {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playback else { return }
        do {
            try HLSAudioSessionGate.activate {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
            }
        } catch {
            MidgarLog.notice("Favorites soundboard: audio session failed: \(error.localizedDescription)", category: .playback)
        }
    }
}
