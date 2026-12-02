import AVFoundation
import Combine
import EmbrCore
import MidgarCore

/// The players behind the clip feed. Only the clip on screen and its neighbours hold a player, so swiping lands on a
/// clip that is already buffering and memory stays at three short MP4s however long the feed gets. The clip on screen
/// loops; the others wait paused on their first frame.
@MainActor
final class ClipPlayerWindow {
    struct Progress: Equatable {
        let clipID: String
        let fraction: Double
        let current: TimeInterval
        let duration: TimeInterval
    }

    /// The clip on screen's position, about 20 times a second while it plays.
    let progress = PassthroughSubject<Progress, Never>()
    /// A clip whose item failed to load, so its cell can offer a retry.
    let failed = PassthroughSubject<String, Never>()
    /// Whether the clip on screen is waiting for more data than it has.
    let buffering = PassthroughSubject<Bool, Never>()

    /// The speed every clip plays at: the viewer's choice, or twice it while they hold the video down.
    private(set) var rate: Float = 1.0

    private final class Slot {
        let player: AVPlayer
        let url: URL
        var endObserver: NSObjectProtocol?
        var statusObservation: NSKeyValueObservation?

        init(url: URL) {
            self.url = url
            let item = AVPlayerItem(url: url)
            item.preferredForwardBufferDuration = 4
            player = AVPlayer(playerItem: item)
            player.automaticallyWaitsToMinimizeStalling = false
            player.actionAtItemEnd = .pause
        }
    }

    private var slots: [String: Slot] = [:]
    private var activeID: String?
    private var timeObserver: Any?
    private var timeObserverOwner: AVPlayer?
    private let defaults: UserDefaults
    private(set) var isMuted: Bool
    private var userPaused = false
    private var bufferingNow = false
    private var bufferingOwner: AVPlayer?
    private var bufferingObservations: [NSKeyValueObservation] = []
    private var pendingSeek: (clipID: String, fraction: Double)?
    private var pendingSeekTask: Task<Void, Never>?
    private var lastSeekTime: TimeInterval = 0

    private static let mutedKey = "clips.feed.muted"
    private static let rateKey = "clips.feed.rate"
    private static let seekInterval: TimeInterval = 0.08
    private static let minimumRate: Float = 0.5
    private static let maximumRate: Float = 2.0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isMuted = defaults.bool(forKey: Self.mutedKey)
        if let stored = defaults.object(forKey: Self.rateKey) as? Double {
            rate = Self.clamped(Float(stored))
        }
    }

    /// The player for a clip, made the first time it is asked for with a URL.
    func player(for clipID: String, url: URL) -> AVPlayer {
        if let slot = slots[clipID], slot.url == url { return slot.player }
        discard(clipID)
        let slot = Slot(url: url)
        slot.player.isMuted = isMuted
        slot.player.defaultRate = rate
        slot.endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: slot.player.currentItem,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.loop(clipID) }
        }
        slot.statusObservation = slot.player.currentItem?.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let reason = item.error.map { "\($0)" } ?? "unknown"
            Task { @MainActor in
                MidgarLog.notice("clip \(clipID) failed to load: \(reason)", category: .playback)
                self?.failed.send(clipID)
            }
        }
        slots[clipID] = slot
        return slot.player
    }

    /// The player already made for a clip, if any.
    func existingPlayer(for clipID: String) -> AVPlayer? {
        slots[clipID]?.player
    }

    /// Makes `clipID` the clip on screen: it plays unless the viewer paused, every other clip pauses at its start.
    func activate(_ clipID: String) {
        guard activeID != clipID else {
            resumeIfAllowed()
            refreshBuffering()
            return
        }
        cancelPendingSeek()
        publishBuffering(false)
        if let previous = activeID, let slot = slots[previous] {
            slot.player.pause()
            slot.player.seek(to: .zero)
        }
        activeID = clipID
        userPaused = false
        observeTime()
        if let player = slots[clipID]?.player { observeBuffering(for: player) }
        resumeIfAllowed()
    }

    /// Keeps players only for `clipIDs`, the clip on screen and its neighbours.
    func keep(only clipIDs: Set<String>) {
        for clipID in slots.keys where !clipIDs.contains(clipID) {
            discard(clipID)
        }
    }

    var isPlaying: Bool {
        guard let activeID, let player = slots[activeID]?.player else { return false }
        return player.timeControlStatus != .paused
    }

    /// The clip on screen's position, or 0 before its player knows it.
    var currentTime: TimeInterval {
        guard let activeID, let player = slots[activeID]?.player else { return 0 }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }

    /// The clip on screen's length, or 0 before its item knows it.
    var duration: TimeInterval {
        guard let activeID else { return 0 }
        let seconds = slots[activeID]?.player.currentItem?.duration.seconds ?? 0
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }

    /// Pauses or resumes the clip on screen by the viewer's choice.
    func togglePlayback() {
        guard let activeID, let player = slots[activeID]?.player else { return }
        if player.timeControlStatus == .paused {
            userPaused = false
            player.play()
            refreshBuffering()
        } else {
            userPaused = true
            player.pause()
            publishBuffering(false)
        }
    }

    /// Pauses everything for a reason that isn't the viewer's choice: the feed left the screen or the app went away.
    func suspend() {
        slots.values.forEach { $0.player.pause() }
        publishBuffering(false)
    }

    /// Plays the clip on screen again after `suspend()`, unless the viewer had paused it.
    func resumeIfAllowed() {
        guard !userPaused, let activeID, let player = slots[activeID]?.player else { return }
        player.play()
        refreshBuffering()
    }

    func setMuted(_ muted: Bool, defaults: UserDefaults = .standard) {
        isMuted = muted
        defaults.set(muted, forKey: Self.mutedKey)
        slots.values.forEach { $0.player.isMuted = muted }
    }

    /// Plays every clip, and the ones made later, at `rate`, kept between half and double speed and remembered.
    func setRate(_ rate: Float) {
        let clamped = Self.clamped(rate)
        self.rate = clamped
        defaults.set(Double(clamped), forKey: Self.rateKey)
        for slot in slots.values {
            slot.player.defaultRate = clamped
            if slot.player.timeControlStatus != .paused { slot.player.rate = clamped }
        }
    }

    /// Caps the bandwidth every clip, and the ones made later, may take and remembers the choice.
    /// Moves the clip to `fraction` of its length. A scrub only starts a seek every 80 ms, always landing on the last
    /// place the viewer asked for; `commit` moves on the spot, for the end of a drag or a double tap.
    func seek(_ clipID: String, to fraction: Double, commit: Bool = true) {
        let clamped = min(max(fraction, 0), 1)
        let now = ProcessInfo.processInfo.systemUptime
        guard !commit, now - lastSeekTime < Self.seekInterval else {
            cancelPendingSeek()
            lastSeekTime = now
            applySeek(clipID, to: clamped)
            return
        }
        pendingSeek = (clipID, clamped)
        schedulePendingSeek(after: Self.seekInterval - (now - lastSeekTime))
    }

    func tearDown() {
        cancelPendingSeek()
        publishBuffering(false)
        clearBufferingObservations()
        removeTimeObserver()
        for clipID in Array(slots.keys) { discard(clipID) }
        activeID = nil
    }

    private static func clamped(_ rate: Float) -> Float {
        min(max(rate, minimumRate), maximumRate)
    }

    private func applySeek(_ clipID: String, to fraction: Double) {
        guard let player = slots[clipID]?.player, let item = player.currentItem else { return }
        let duration = item.duration.seconds
        guard duration.isFinite, duration > 0 else { return }
        let target = CMTime(seconds: duration * fraction, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func schedulePendingSeek(after delay: TimeInterval) {
        pendingSeekTask?.cancel()
        pendingSeekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(delay, 0)))
            guard !Task.isCancelled, let self else { return }
            self.flushPendingSeek()
        }
    }

    private func flushPendingSeek() {
        pendingSeekTask = nil
        guard let pending = pendingSeek else { return }
        pendingSeek = nil
        lastSeekTime = ProcessInfo.processInfo.systemUptime
        applySeek(pending.clipID, to: pending.fraction)
    }

    private func cancelPendingSeek() {
        pendingSeekTask?.cancel()
        pendingSeekTask = nil
        pendingSeek = nil
    }

    private func loop(_ clipID: String) {
        guard let player = slots[clipID]?.player else { return }
        player.seek(to: .zero)
        if clipID == activeID, !userPaused { player.play() }
    }

    private func discard(_ clipID: String) {
        guard let slot = slots.removeValue(forKey: clipID) else { return }
        if let endObserver = slot.endObserver { NotificationCenter.default.removeObserver(endObserver) }
        slot.statusObservation?.invalidate()
        if timeObserverOwner === slot.player { removeTimeObserver() }
        if bufferingOwner === slot.player {
            clearBufferingObservations()
            publishBuffering(false)
        }
        slot.player.pause()
        slot.player.replaceCurrentItem(with: nil)
    }

    private func observeTime() {
        removeTimeObserver()
        guard let activeID, let player = slots[activeID]?.player else { return }
        let interval = CMTime(value: 1, timescale: 20)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, time.seconds.isFinite,
                      let duration = self.slots[activeID]?.player.currentItem?.duration.seconds,
                      duration.isFinite, duration > 0 else { return }
                let current = min(max(time.seconds, 0), duration)
                self.progress.send(Progress(clipID: activeID, fraction: current / duration, current: current, duration: duration))
            }
        }
        timeObserverOwner = player
    }

    private func removeTimeObserver() {
        if let timeObserver, let owner = timeObserverOwner {
            owner.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        timeObserverOwner = nil
    }

    /// Watches the clip on screen for a stall: the player waiting on the network or an item with nothing buffered.
    private func observeBuffering(for player: AVPlayer) {
        guard bufferingOwner !== player else {
            refreshBuffering()
            return
        }
        clearBufferingObservations()
        bufferingOwner = player
        bufferingObservations = [
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refreshBuffering() }
            },
        ]
        if let item = player.currentItem {
            bufferingObservations.append(item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refreshBuffering() }
            })
        }
        refreshBuffering()
    }

    private func clearBufferingObservations() {
        bufferingObservations.forEach { $0.invalidate() }
        bufferingObservations.removeAll()
        bufferingOwner = nil
    }

    private func refreshBuffering() {
        guard let activeID, let player = slots[activeID]?.player else {
            publishBuffering(false)
            return
        }
        let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        let empty = player.currentItem?.isPlaybackBufferEmpty ?? false
        publishBuffering(player.timeControlStatus != .paused && (waiting || empty))
    }

    private func publishBuffering(_ value: Bool) {
        guard value != bufferingNow else { return }
        bufferingNow = value
        buffering.send(value)
    }
}
