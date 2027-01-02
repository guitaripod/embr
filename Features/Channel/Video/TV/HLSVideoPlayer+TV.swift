import AVFoundation
import EmbrCore
import MidgarCore
import QuartzCore

/// A live stream on a TV, by AirPlay or a cable. The item goes on as it is: the TV loads the stream's pieces itself and has
/// this device write its playlists, in Hyper too, so taking the picture over costs neither a reload nor another ad. A TV
/// that does not get on with that is given the worker's playlists (`TVSupply`), and one that has fallen behind is brought
/// back to live (`TVCatchUp`).
extension HLSVideoPlayer {
    /// What the player knows about the TV that has the sound.
    struct TVState {
        let name: String
        var watch = TVWatch()
        var catchUp: TVCatchUp
        let playsHyper: Bool
        var lastTime = 0.0
        /// Whether it has had the picture, and not only the sound.
        var hasHadPicture = false

        init(name: String, playsHyper: Bool) {
            self.name = name
            self.playsHyper = playsHyper
            catchUp = TVCatchUp(playsHyper: playsHyper)
        }
    }

    /// Whether the worker writes the playlists of the TV that has the sound.
    var isFedByWorker: Bool { tvSupply == .worker }
    /// Whether the TV that has the sound, or this device while none has, can be given Hyper's playlists.
    var takesHyper: Bool { tvSupply.map { $0 == .asPlayed } ?? true }

    /// Follows the sound to another TV, or back.
    func followOutput(named name: String?) {
        guard name != tv?.name else { return }
        tv = name.map { TVState(name: $0, playsHyper: pinsVariant) }
        setTVSupply(name.map(TVSupplyBook.shared.supply))
    }

    /// The TV has the picture. What it did until now was this device playing on.
    func tvTookPicture() {
        guard tv?.hasHadPicture == false else { return }
        tv?.hasHadPicture = true
        tv?.watch = TVWatch()
        clock.changeScreen()
    }

    /// Brings the picture on a TV to live by the stream's clock, and says whether it could. While the app is not in front
    /// the player no longer hears where the list ends (iOS 18.7), and a jump to that end took a TV back by 20 seconds.
    func seekTVToLive() -> Bool {
        guard let tv, tv.hasHadPicture, let item = currentItem, let date = pictureDate else { return false }
        let late = Date().timeIntervalSince(date) - tv.catchUp.usual
        if late > 1 { jump(to: item.currentTime() + CMTime(seconds: late, preferredTimescale: 600)) }
        return true
    }

    /// Looks after the TV every two seconds: whether it gets on with what it was given, and whether it is still at live.
    func lookAfterTV(latency: TimeInterval?, isInAd: Bool) {
        guard var state = tv, readsTwitchDirectly else { return }
        if state.playsHyper != pinsVariant {
            let hasHadPicture = state.hasHadPicture
            state = TVState(name: state.name, playsHyper: pinsVariant)
            state.hasHadPicture = hasHadPicture
        }
        let now = CACurrentMediaTime(), time = player.currentTime().seconds
        let moves = player.timeControlStatus == .playing && abs(time - state.lastTime) > 0.5
        let isAsked = playbackIntended && player.timeControlStatus != .paused && !isBehind && !isInAd
        state.lastTime = time
        if let length = rewind.deck.longestPiece { state.catchUp.expect(piecesOf: length) }
        let verdict = state.watch.look(at: now, isPlaying: moves, isAsked: isAsked)
        let move = state.catchUp.look(at: now, latency: isAsked && moves ? latency : nil)
        let hasBegun = state.watch.hasBegun
        tv = state
        switch verdict {
        case .refused: if turnTV("never began to play", isLasting: true) { return }
        case .keepsStopping: if turnTV("keeps stopping", isLasting: false) { return }
        case .fine: break
        }
        if hasBegun { TVSupplyBook.shared.settle(state.name) }
        guard let move else { return }
        MidgarLog.info(String(format: "HLS TV %.1f s behind live, %@", latency ?? 0, move == .jump ? "jumps to live" : "begins again at live"), category: .playback)
        switch move {
        case .jump: seekToLive()
        case .restart: putOnLive(playing: playbackIntended)
        }
    }

    /// Takes in that the item failed. True when a TV had only just been given it and is given something else instead.
    func tvFailed() -> Bool {
        guard let state = tv, readsTwitchDirectly, !state.watch.hasBegun else { return false }
        return turnTV("could not open it", isLasting: true)
    }

    /// Gives the TV the next thing to play from, and the page loads that.
    private func turnTV(_ reason: String, isLasting: Bool) -> Bool {
        guard let name = tv?.name, let supply = tvSupply, let next = supply.next(playingHyper: pinsVariant) else { return false }
        MidgarLog.notice("HLS TV \(reason), supply \(supply) -> \(next)", category: .playback)
        tv = TVState(name: name, playsHyper: pinsVariant)
        TVSupplyBook.shared.turn(name, to: next, isLasting: isLasting)
        setTVSupply(next)
        return true
    }

    /// Follows a TV that takes the picture, gives it back or did not get on with what it was given. Only the worker's
    /// playlists need a load of their own. A viewer who was back in the stream is at live on a TV.
    func followRoute() {
        guard readsTwitchDirectly, player.currentItem != nil, let resolution else { return }
        if !pinsVariant, (directMasterURL(for: resolution) != nil) != playsDirect {
            MidgarLog.info("HLS route, playlists \(playsDirect ? "through the worker" : "on device")", category: .playback)
            rewind.leave()
            rewind.changes.send()
            load(resolution, playing: playbackIntended)
        } else if routesToTV, isBehind {
            putOnLive(playing: playbackIntended)
        }
    }
}
