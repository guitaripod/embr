import EmbrCore
import Foundation
import MidgarCore

/// Taking up a Twitch session, and the next one before it runs out, which it does after about twenty minutes.
extension VideoViewController {
    /// Plays `resolved` in the latency mode asked for now.
    func begin(_ resolved: PlaybackResolution) {
        let current = effectiveLatency(for: resolved)
        let resolution = inLatency(resolved, current)
        lastResolution = resolution
        playingLatency = current
        let hyper = current == .hyper && !(player is WebViewPlayer)
        if let hls = player as? HLSVideoPlayer {
            hls.pinsVariant = hyper
            hls.readsTwitchDirectly = source.isLive
        }
        overlay.setHyperLatency(hyper)
        settleHyperTaste(playing: current, offered: resolved.offersHyper)
        player.load(resolution)
        listening?.streamLoaded(resolution, isLive: source.isLive)
        scheduleTokenRefresh(resolution.expiresAt)
    }

    /// Takes a new session before the old one runs out. A stream the viewer paused waits with it until they play on: it
    /// would start by itself or lose its place.
    func renewSession() {
        sessionIsOld = currentState == .paused
        guard !sessionIsOld else { return }
        reload(preservingPosition: true)
    }

    /// How long before a session runs out the next one is looked for, where what plays can go over to it, and where the
    /// stream is loaded again for it.
    private static let handoverLead: TimeInterval = 240
    private static let reloadLead: TimeInterval = 120
    private static let handoverRetry: TimeInterval = 30

    func scheduleTokenRefresh(_ expiresAt: Date?) {
        refreshWork?.cancel()
        refreshWork = nil
        sessionIsOld = false
        guard !isClipSource else { return }
        let lead = (player as? HLSVideoPlayer)?.readsTwitchDirectly == true ? Self.handoverLead : Self.reloadLead
        var interval: TimeInterval = expiresAt.map { max(60, $0.timeIntervalSinceNow - lead) } ?? (50 * 60)
        #if DEBUG
        interval = ScreenshotRouter.option("RenewEvery").flatMap(TimeInterval.init) ?? interval
        #endif
        let work = DispatchWorkItem { [weak self] in
            MidgarLog.info("playback token nearing expiry, re-resolving", category: .playback)
            self?.playOnInNextSession(until: expiresAt.map { $0.addingTimeInterval(-Self.reloadLead) })
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
    }

    /// Has what plays go over to a new session without stopping, or loads the stream again for one where that cannot be
    /// done. While no new session is to be had the stream plays on in this one and asks again, until `deadline`.
    private func playOnInNextSession(until deadline: Date?) {
        guard currentState != .paused, let hls = player as? HLSVideoPlayer, hls.canCarryOver else { return renewSession() }
        renewalTask?.cancel()
        renewalTask = Task { [weak self] in
            guard let self else { return }
            let pass = self.wantsHyperLink ? await self.hyperPass() : nil
            guard let resolved = try? await self.resolve(hyper: pass) else {
                try? await Task.sleep(for: .seconds(Self.handoverRetry))
                guard !Task.isCancelled else { return }
                return deadline.map { $0 > Date() } == true ? self.playOnInNextSession(until: deadline) : self.renewSession()
            }
            let latency = self.effectiveLatency(for: resolved), resolution = self.inLatency(resolved, latency)
            let isCarriedOver = latency == self.playingLatency ? await hls.carryOver(to: resolution) : false
            guard !Task.isCancelled else { return }
            self.renewalTask = nil
            guard isCarriedOver else {
                guard self.currentState != .paused else { return self.sessionIsOld = true }
                return self.begin(resolved)
            }
            self.lastResolution = resolution
            self.listening?.streamLoaded(resolution, isLive: true)
            self.scheduleTokenRefresh(resolution.expiresAt)
        }
    }
}
