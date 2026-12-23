#if DEBUG
import EmbrCore
import MidgarCore
import UIKit

/// What the worker says of a stream that is over.
private struct EndedStream: PlaybackResolving {
    func resolveLive(channelLogin: String, hyper: HyperPass?) async throws -> PlaybackResolution { throw APIError.notFound }
    func resolveVOD(videoID: String) async throws -> PlaybackResolution { throw APIError.notFound }
}

extension VideoViewController {
    /// Goes through a live stream without hands. `SHOT_REWIND=<step>,<step>…` takes one step every `SHOT_REWINDSTEP`
    /// seconds from `SHOT_REWINDAT` on: a number goes to that many seconds behind live, `live` back to live, `+10` and
    /// `-10` skip, `pause` and `play` do what they say, `scrub<seconds>` holds the scrub bar there and `drop` lets it go,
    /// `menu` lists the farther jumps in the log, `chat` shows only the chat, `sound` and `picture` go over to sound alone
    /// and back, `renew` takes a new session as one that runs out does, `end` finds that the stream is over when it asks for
    /// one, `web` gives up on this player for Twitch's own. `past` opens a past broadcast of the channel from the list of its
    /// videos, `back` leaves the page in front, and `press` presses play on the lock screen. `speed<rate>` plays at that
    /// speed, and `need<seconds>` has something want the picture that much farther behind live than the stream plays by
    /// itself, which `need0` takes back. Each step logs where the picture then is (`rewind check:`).
    /// `SHOT_CONTROLS=1` keeps the player's controls up.
    func poseRewindIfAsked() {
        if ScreenshotRouter.option("Controls") == "1" {
            for second in 1 ... 60 { ScreenshotRouter.after(Double(second)) { [weak self] in self?.overlay.showControls() } }
        }
        guard source.isLive, let steps = ScreenshotRouter.option("Rewind")?.split(separator: ",").map(String.init) else { return }
        let start = ScreenshotRouter.option("RewindAt").flatMap(Double.init) ?? 6
        let pace = ScreenshotRouter.option("RewindStep").flatMap(Double.init) ?? 6
        for (index, step) in steps.enumerated() {
            ScreenshotRouter.after(start + Double(index) * pace) { [weak self] in self?.take(step, reportingAfter: pace - 0.5) }
        }
    }

    private func take(_ step: String, reportingAfter pause: TimeInterval) {
        guard let rewinding else { return }
        let asked: Double? = rewinding.reach.flatMap { reach in
            if let behind = Double(step), !step.hasPrefix("+"), !step.hasPrefix("-") { return reach.live - behind }
            return Double(step).flatMap { seconds in rewinding.moment.map { $0 + seconds } }
        }
        let began = Date()
        switch step {
        case "live": goLive()
        case "pause": player.pause()
        case "play": videoOverlayDidTapPlayPause(overlay)
        case "watch": videoOverlayDidTapMissed(overlay)
        case "drop": overlay.holdScrubForScreenshot(nil)
        case "chat": (parent as? ChannelViewController)?.setChatOnly(true)
        case "sound": setAudioOnly(true)
        case "picture": setAudioOnly(false)
        case "renew": renewSession()
        case "web": swapToWebPlayer()
        case "past": openPastBroadcast()
        case "back": navigationController?.popViewController(animated: true)
        case "press": NowPlayingCoordinator.pressed(.play)
        case "end":
            resolver = EndedStream()
            renewSession()
        case "menu": MidgarLog.info("rewind check: jumps \(videoOverlayRewindChoices(overlay).map(\.title))", category: .playback)
        case _ where step.hasPrefix("scrub"): overlay.holdScrubForScreenshot(Double(step.dropFirst(5)))
        case _ where step.hasPrefix("need"): poseNeed(Double(step.dropFirst(4)) ?? 0)
        case _ where step.hasPrefix("speed"): applyRate(Float(step.dropFirst(5)) ?? 1)
        case _ where step.hasPrefix("+") || step.hasPrefix("-"): skip(by: Double(step) ?? 0)
        default: if let asked { goBack(to: asked) }
        }
        if let asked { Task { [weak self] in await self?.reportArrival(at: asked, of: step, since: began, within: pause) } }
        ScreenshotRouter.after(pause) { [weak self] in self?.reportRewind(step) }
    }

    private func poseNeed(_ more: Double) {
        guard let player = player as? HLSVideoPlayer else { return }
        player.need(more > 0 ? (player.pace.natural ?? 0) + more : nil)
    }

    private func openPastBroadcast() {
        guard let channel = (parent as? ChannelViewController)?.channel else { return }
        navigationController?.pushViewController(ChannelVideosViewController(broadcasterID: channel.id, channelName: channel.broadcasterName), animated: true)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let past = try? await AppContainer.shared.api.videos(userID: channel.id, after: nil, first: 2).items.last else { return }
            self?.navigationController?.pushViewController(VODViewController(vod: past), animated: true)
        }
    }

    private func reportArrival(at asked: Double, of step: String, since began: Date, within patience: TimeInterval) async {
        while Date().timeIntervalSince(began) < patience {
            try? await Task.sleep(for: .milliseconds(40))
            guard let rewinding, !rewinding.isOnItsWay, currentState == .playing || currentState == .paused, let moment = rewinding.moment else { continue }
            let took = Date().timeIntervalSince(began)
            return MidgarLog.info(String(format: "rewind check: %@ there after %.2f s, %+.2f s from where it was sent", step, took, moment - asked), category: .playback)
        }
        MidgarLog.info("rewind check: \(step) never got there", category: .playback)
    }

    private func reportRewind(_ step: String) {
        guard let rewinding, let reach = rewinding.reach else { return MidgarLog.info("rewind check: after \(step), nothing to go back in", category: .playback) }
        let behind = rewinding.moment.map(reach.behind) ?? -1
        MidgarLog.info(String(format: "rewind check: after %@, %.1f s behind live, %@, reaches %.0f s back%@, %@", step, behind, rewinding.placeName, reach.furthest, reach.isRecorded ? " (recorded)" : "", String(describing: currentState)), category: .playback)
    }
}

extension VideoOverlayView {
    /// Holds a live stream's scrub bar `behind` seconds behind live, or lets it go where it is.
    func holdScrubForScreenshot(_ behind: Double?) {
        guard let behind else { return scrubEnded() }
        if !isScrubbing { scrubBegan() }
        scrubber.value = Float(RewindScale.fraction(behind: behind, furthest: rewind.furthestWhileScrubbing))
        scrubChanged()
    }
}
#endif
