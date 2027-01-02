import AVFoundation
import Combine
import EmbrCore
import MidgarCore
import QuartzCore

/// Going back in a live stream. One player shows one of three items: the live playlist, the tape of the last minutes, or
/// the recording Twitch is writing where the streamer keeps recordings. All three carry the stream's program dates, so
/// everything else on the page goes on telling time as it did.
extension HLSVideoPlayer: Rewinding {
    /// The tape is read on for a paused viewer for as long as it reaches back.
    private static let pausePatience: TimeInterval = LiveTape.span
    /// Twitch lists 28 seconds, so reading this often misses nothing.
    private static let readEvery: TimeInterval = 9
    /// A recording that stands again this few seconds after it was put on is over, whether it says so or not.
    private static let rescueStride = 5.0
    /// A stream that has just begun has no recording yet, so a new session asks again.
    private static let askEvery: TimeInterval = 60

    var rewindPublisher: AnyPublisher<Void, Never> { rewind.changes.eraseToAnyPublisher() }
    var isBehind: Bool { rewind.place != .live }
    var isStreamGoingOn: Bool { rewind.deck.isGoingOn }
    #if DEBUG
    var isOnItsWay: Bool { rewind.target != nil }
    var placeName: String {
        let held = rewind.deck.stretch.map { $0.upperBound - $0.lowerBound } ?? 0
        let rates = (currentItem?.accessLog()?.events ?? []).map { String(format: "%.1f", $0.indicatedBitrate / 1_000_000) }.joined(separator: ", ")
        return "\(rewind.place.rawValue) at \(rates) Mbit/s and speed \(player.rate) with \(Int(secondsToEnd ?? 0)) s ahead, tape \(Int(held)) s in \(rewind.deck.quality ?? "nothing") read \(String(format: "%.1f", rewind.deck.age)) s ago"
    }
    #endif
    var moment: Double? { rewind.target ?? pictureDate?.timeIntervalSince1970 ?? rewind.lastMoment }
    var recording: RunningRecording? { rewind.recording?.recording }
    var openRecording: OpenRecording? { rewind.recording }
    var recordingStart: Double? { rewind.recording.map { rewind.deck.recordingStart ?? $0.recording.zero } }
    var playsRecording: Bool { rewind.place == .recording }
    var sounds: SoundTape? { rewind.deck.sounds }

    var reach: RewindReach? {
        guard playsDirect || pinsVariant, !routesToTV else { return nil }
        return RewindReach(
            now: Date().timeIntervalSince1970,
            latency: rewind.liveLatency,
            tape: rewind.deck.stretch,
            recording: recordingStart
        )
    }

    func go(to moment: Double) {
        guard let stop = reach?.stop(at: moment, from: rewind.place) else { return }
        open(stop)
    }

    func goLive() {
        guard isBehind else { return seekToLive() }
        putOnLive(playing: true)
    }

    /// Plays the stream from live on as a fresh item of the session it is in.
    func putOnLive(playing: Bool) {
        let isLeaving = isBehind
        rewind.leave()
        setRate(1)
        if isLeaving { MidgarLog.info("rewind: back to live\(rewind.isRenewing ? " in a new session" : "")", category: .playback) }
        if rewind.isRenewing, let resolution {
            load(resolution, playing: playing)
        } else if pinsVariant, let pinnedQuality {
            change(to: makeItem(pinnedQuality.url), playing: playing)
        } else if let audio = currentQuality, audio.isAudioOnly {
            change(to: makeItem(audio.url), playing: playing)
        } else if let directMaster {
            change(to: makeItem(directMaster.url, seed: directMaster.text), playing: playing)
        } else if let resolution {
            load(resolution, playing: playing)
        }
        rewind.changes.send()
    }

    func findRecording(of login: String) {
        guard rewind.recording == nil, Date().timeIntervalSince(rewind.askedAt) > Self.askEvery else { return }
        rewind.askedAt = Date()
        Task { [weak self] in
            let found = await RecordingFinder().recording(of: login)
            guard let self else { return }
            self.rewind.recording = found
            MidgarLog.info("rewind: \(found == nil ? "no recording" : "recorded since \(Int(found?.recording.zero ?? 0))")", category: .playback)
            self.rewind.changes.send()
        }
    }

    func outliveStream() -> Bool {
        guard isBehind else { return false }
        guard isBroken else { return true }
        guard let moment = rewind.target ?? rewind.lastMoment, rewind.rescuedAt.map({ moment > $0 + Self.rescueStride }) ?? true,
              let stop = reach?.rescue(at: moment) else { return false }
        rewind.rescuedAt = moment
        rewind.target = stop.moment
        put(on: stop)
        return true
    }

    func forgetStream() {
        rewind.leave()
        rewind.recording = nil
        rewind.askedAt = .distantPast
        rewind.rescuedAt = nil
        rewind.deck.forgetRecording()
        rewind.changes.send()
    }

    /// Whether the item cannot go on by itself.
    private var isBroken: Bool { currentItem?.status != .readyToPlay || player.timeControlStatus == .waitingToPlayAtSpecifiedRate || hasEnded }

    private func open(_ stop: RewindReach.Stop) {
        guard stop.place != .live else { return goLive() }
        rewind.target = stop.moment
        if stop.place == rewind.place {
            if currentItem?.status == .readyToPlay { seekItem(to: stop.moment) }
        } else {
            put(on: stop)
        }
        rewind.changes.send()
    }

    /// Plays `stop` from the tape or the recording in place of what plays now.
    private func put(on stop: RewindReach.Stop) {
        MidgarLog.info("rewind: \(rewind.place.rawValue) -> \(stop.place.rawValue), \(Int(Date().timeIntervalSince1970 - stop.moment)) s behind now", category: .playback)
        rewind.place = stop.place
        rewind.seek = nil
        let item: AVPlayerItem
        if stop.place == .recording, let open = rewind.recording {
            let made = TwitchPlaylistLoader.item(playing: open.master, reading: .recording(open.recording, opensAt: stop.moment), deck: rewind.deck, seed: open.text)
            (item, rewind.loader) = (made.item, made.loader)
        } else {
            let made = TapeLoader.item(playing: rewind.deck, from: stop.moment)
            (item, rewind.loader) = (made.item, made.loader)
        }
        change(to: item, playing: playbackIntended)
        holdAwayFromLive(item)
        if stop.place == .recording { item.preferredPeakBitRate = recordingBitRate }
    }

    private func seekItem(to moment: Double) {
        guard let item = currentItem else { return }
        let seek = rewind.beginSeek()
        item.cancelPendingSeeks()
        clock.settle(from: CACurrentMediaTime())
        item.seek(to: Date(timeIntervalSince1970: moment)) { [weak self] finished in
            Task { @MainActor in
                guard let self, item === self.currentItem, self.rewind.endSeek(seek) else { return }
                self.clock.forget()
                if finished, self.rewind.target == moment { self.rewind.target = nil }
            }
        }
    }

    /// The peak bit rate that keeps the recording at the quality the viewer picked for the stream, or in its smallest picture
    /// for a listener, and 0 to let it choose.
    private var recordingBitRate: Double {
        let pictures = rewind.recording?.qualities.filter { !$0.isAudioOnly } ?? []
        return Double(currentQuality?.counterpart(in: pictures)?.bandwidth ?? 0)
    }

    /// A quality picked while back in the stream: a recording changes over by itself, the tape takes its next pieces from
    /// it, and live starts with it.
    func followPicked(_ quality: StreamQuality?) {
        switch rewind.place {
        case .recording: currentItem?.preferredPeakBitRate = recordingBitRate
        case .tape: if let quality, !quality.isAudioOnly { rewind.deck.follow(quality) }
        case .live: break
        }
    }

    /// The tape holds pictures and nothing else, so for a listener it goes on in the smallest of them. With the picture its
    /// former quality comes back, or Auto's for a viewer who has only listened so far.
    func tapeFollowsSound(_ isAlone: Bool) {
        let pictures = availableQualities.filter { !$0.isAudioOnly && ($0.bandwidth ?? 0) > 0 }
        if isAlone {
            guard let smallest = pictures.min(by: { ($0.bandwidth ?? 0) < ($1.bandwidth ?? 0) }) else { return }
            rewind.pictureQuality = rewind.pictureQuality ?? rewind.deck.quality
            rewind.deck.follow(smallest)
        } else {
            let former = rewind.pictureQuality
            rewind.pictureQuality = nil
            if let quality = LiveLatency.hyperQuality(from: pictures, preferredName: former) { rewind.deck.follow(quality) }
        }
    }

    /// Takes over a new session's addresses while the viewer is back in the stream. What plays goes on; the tape reads on
    /// and live will start at the new ones. A picture that had failed is put on again where it was.
    func renew(with resolution: PlaybackResolution) {
        self.resolution = resolution
        rewind.isRenewing = true
        rewind.deck.sounds.follow(nil)
        loadGeneration += 1
        let generation = loadGeneration
        let isBroken = isBroken
        Task { [weak self] in
            var text: String?
            if let upstream = resolution.upstreamMasterURL { text = await self?.master(at: upstream) }
            guard let self, self.loadGeneration == generation, self.isBehind else { return }
            self.rewind.isRenewing = false
            let parsed = text.map(HLSPlaylistParser.qualities) ?? []
            guard let upstream = resolution.upstreamMasterURL, let text, !parsed.isEmpty else {
                self.rewind.leave()
                self.rewind.changes.send()
                return self.load(resolution, playing: self.playbackIntended)
            }
            self.adopt(parsed)
            self.directMaster = (upstream, text)
            self.playsDirect = !self.pinsVariant
            self.pinnedQuality = self.pinnedAmongQualities
            MidgarLog.info("rewind: new session taken over\(isBroken ? ", picture put on again" : "")", category: .playback)
            await self.readTape()
            guard self.loadGeneration == generation, self.isBehind else { return }
            guard isBroken, let moment = self.rewind.target ?? self.rewind.lastMoment, let stop = self.reach?.stop(at: moment, from: .live) else {
                return self.reflectTimeControlStatus()
            }
            guard stop.place != .live else { return self.putOnLive(playing: self.playbackIntended) }
            self.rewind.target = stop.moment
            self.put(on: stop)
        }
    }

    /// Runs twice a second while the picture moves and every two seconds in any case: notes where the picture is, takes it
    /// on where what plays has no more, and keeps the tape read.
    func followRewind() {
        if rewind.place != .tape { keepTape() }
        if keepsTape, ListeningLanguages.isSupported, ListeningController.mayUseData() { rewind.deck.sounds.keep() }
        guard isBehind, let date = pictureDate?.timeIntervalSince1970 else { return }
        if let target = rewind.target {
            guard rewind.seek == nil else { return }
            guard abs(date - target) <= 1 else { return seekItem(to: target) }
            rewind.target = nil
        }
        rewind.lastMoment = date
        let stop = RewindReach.Stop(place: rewind.place, moment: date)
        guard playbackIntended, let reach, let next = reach.next(after: stop) ?? (pace.isShort ? reach.hurry(from: stop) : nil) else { return }
        MidgarLog.info("rewind: \(rewind.place.rawValue) ran out", category: .playback)
        open(next)
    }

    /// What Hyper plays of the stream: its sound for a listener, otherwise the picture the viewer picked or Auto's.
    var pinnedAmongQualities: StreamQuality? {
        guard pinsVariant else { return nil }
        if let currentQuality, currentQuality.isAudioOnly { return currentQuality }
        return LiveLatency.hyperQuality(from: availableQualities, preferredName: currentQuality?.name)
    }

    private func readTape() async {
        await withCheckedContinuation { continuation in rewind.deck.read { _ in continuation.resume() } }
    }

    /// Whether the last minutes are worth holding on to: not on a TV, and not for a viewer who paused and stayed away.
    private var keepsTape: Bool {
        guard playsDirect || pinsVariant, !routesToTV else { return false }
        return rewind.pausedAt.map { Date().timeIntervalSince($0) <= Self.pausePatience } ?? true
    }

    private func keepTape() {
        guard keepsTape, !rewind.isReading, rewind.deck.age > Self.readEvery else { return }
        rewind.isReading = true
        rewind.deck.read { [weak self] _ in
            Task { @MainActor in self?.rewind.isReading = false }
        }
    }
}
