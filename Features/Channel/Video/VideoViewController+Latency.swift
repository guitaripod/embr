import UIKit
import EmbrCore
import MidgarCore

extension VideoViewController {
    /// The latency mode asked for: Hyper for a Founding Member who turned it on, or on the stream today's taste is
    /// tried on, unless they wait for the subtitles on this one; every other source plays as it always has.
    var requestedLatency: LiveLatency {
        guard case .live(let login) = source, subtitles?.waitsForWords != true else { return .standard }
        #if DEBUG
        if ScreenshotHarness.hyperLatency { return .hyper }
        #endif
        if HyperTasteStore.shared.isTasting(login) { return .hyper }
        return store.current.hyperLowLatencyEnabled && SupporterStore.shared.isSupporter ? .hyper : .standard
    }

    /// Whether a live resolve asks for the session's Hyper link: a Founding Member always does, so turning Hyper on
    /// later keeps the session, and so does the stream today's taste is tried on.
    var wantsHyperLink: Bool {
        guard case .live(let login) = source else { return false }
        return SupporterStore.shared.isSupporter || HyperTasteStore.shared.isTasting(login)
    }

    /// The pass a live resolve shows the worker for the Hyper link.
    func hyperPass() async -> HyperPass? {
        guard case .live(let login) = source else { return nil }
        if SupporterStore.shared.isSupporter, let proof = await SupporterStore.purchaseProof() {
            return .member(proof: proof)
        }
        return HyperTasteStore.shared.isTasting(login) ? .taste : nil
    }

    /// Tries Hyper Low Latency on this stream as today's taste, on a fresh session that carries the Hyper link.
    func startHyperTaste() {
        guard case .live(let login) = source, HyperTasteStore.shared.start(on: login) else { return }
        switchLatency(to: .hyper)
    }

    /// Spends the taste once its stream plays in Hyper, or hands it back when the worker gave no Hyper link, so a
    /// taste that never played costs nothing.
    func settleHyperTaste(playing latency: LiveLatency, offered: Bool) {
        guard case .live(let login) = source, HyperTasteStore.shared.isTasting(login) else { return }
        if latency == .hyper {
            HyperTasteStore.shared.markPlaying(login)
        } else if !offered, takesHyper {
            HyperTasteStore.shared.end(on: login)
        }
    }

    /// The taste ends with the stream it was tried on.
    func endHyperTaste() {
        guard case .live(let login) = source else { return }
        HyperTasteStore.shared.end(on: login)
    }

    /// What Hyper Low Latency is, with the switch, today's taste or the way to Founding Member.
    func presentHyperInfo() {
        var login: String?
        if case .live(let channel) = source, player is HLSVideoPlayer, takesHyper { login = channel }
        let info = HyperLatencyInfoViewController(tasteLogin: login) { [weak self] in self?.startHyperTaste() }
        SheetShape.prepare(info, from: self)
        present(info, animated: true)
    }

    /// The mode a resolution plays in now: Hyper when Settings asks for it and the worker handed over the link, which
    /// it does only for a verified Founding Member while Hyper is switched on, and not on a TV that does not get on with it.
    func effectiveLatency(for resolution: PlaybackResolution) -> LiveLatency {
        guard requestedLatency == .hyper, takesHyper else { return .standard }
        #if DEBUG
        if ScreenshotHarness.hyperLatency { return .hyper }
        #endif
        return resolution.offersHyper ? .hyper : .standard
    }

    /// A live resolution in the mode Settings asks for now, which a switch made while the resolve was in flight may have
    /// changed; anything else as it came.
    func inLatency(_ resolution: PlaybackResolution, _ latency: LiveLatency) -> PlaybackResolution {
        guard case .live = source else { return resolution }
        return resolution.withLatency(latency)
    }

    /// Moves the live stream to the latency mode Settings now asks for on the same Twitch session, so the switch costs
    /// a moment of buffering instead of a fresh preroll.
    func switchLatency(to requested: LiveLatency) {
        guard case .live = source, let resolution = lastResolution,
              let hls = player as? HLSVideoPlayer, !didTeardownPlayer else { return }
        if requested == .hyper, !resolution.offersHyper, wantsHyperLink, takesHyper {
            resolveAgainForHyper()
            return
        }
        let latency = effectiveLatency(for: resolution)
        guard latency != playingLatency else { return }
        let next = resolution.withLatency(latency)
        lastResolution = next
        playingLatency = latency
        hls.pinsVariant = latency == .hyper
        overlay.setHyperLatency(latency == .hyper)
        let playing = streamActive && isPlayingOrStarting
        if playing { overlay.setBuffering(true) }
        hls.load(next, playing: playing)
        MidgarLog.info("live latency -> \(latency.rawValue)\(playing ? "" : " (held)")", category: .playback)
    }

    /// Resolves the stream again for a Founding Member who turned Hyper on while playing a session resolved without
    /// its Hyper link: a new Twitch session, since the old one cannot gain one.
    func resolveAgainForHyper() {
        guard !isResolving else { return }
        MidgarLog.info("live latency -> hyper needs a new session", category: .playback)
        reload(preservingPosition: false)
    }

    /// Whether where the stream plays can be given Hyper's playlists; only a TV that did not get on with them cannot.
    private var takesHyper: Bool { (player as? HLSVideoPlayer)?.takesHyper ?? true }

    private var isPlayingOrStarting: Bool {
        switch currentState {
        case .playing, .buffering, .loading: true
        case .idle, .paused, .ended, .error: false
        }
    }
}
