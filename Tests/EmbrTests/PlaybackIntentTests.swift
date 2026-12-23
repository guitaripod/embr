import EmbrCore
import Foundation
import Testing

@testable import Embr

/// What the viewer asked for last holds, whatever the player was in the middle of.
@MainActor
struct PlaybackIntentTests {
    private static let nowhere = "https://127.0.0.1:9"

    /// A live stream whose playlists nobody serves.
    private var unreachable: PlaybackResolution {
        PlaybackResolution(
            masterPlaylistURL: URL(string: "\(Self.nowhere)/hls/proxy?src=\(Self.nowhere)/master.m3u8")!,
            qualities: [
                StreamQuality(name: "Auto", url: URL(string: "\(Self.nowhere)/auto.m3u8")!),
                StreamQuality(name: "480p", url: URL(string: "\(Self.nowhere)/480p.m3u8")!),
            ],
            expiresAt: nil
        )
    }

    /// The player as soon as it has something to play.
    private func loaded(_ player: HLSVideoPlayer) async {
        for _ in 0 ..< 500 where player.player.currentItem == nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test(arguments: [false, true])
    func aPauseWhileTheStreamIsLookedUpHolds(playsAgain: Bool) async {
        let player = HLSVideoPlayer()
        player.readsTwitchDirectly = true
        player.load(unreachable)
        #expect(player.playbackIntended && player.player.currentItem == nil)
        player.pause()
        if playsAgain { player.play() }
        await loaded(player)
        #expect(player.player.currentItem != nil)
        #expect(player.playbackIntended == playsAgain && (player.player.timeControlStatus != .paused) == playsAgain)
        player.teardown()
    }

    @Test func aQualityPickedForAPausedStreamDoesNotStartIt() async throws {
        let player = HLSVideoPlayer()
        player.load(unreachable)
        await loaded(player)
        player.pause()
        let before = player.player.currentItem
        player.setQuality(try #require(player.availableQualities.last))
        #expect(player.player.currentItem !== before && player.player.timeControlStatus == .paused && !player.playbackIntended)
        player.teardown()
    }

    @Test func liveStartsInTheSessionThatIsOnItsWay() async {
        let player = HLSVideoPlayer()
        player.readsTwitchDirectly = true
        player.load(unreachable)
        await loaded(player)
        player.directMaster = (URL(string: "\(Self.nowhere)/ended.m3u8")!, "#EXTM3U\n")
        player.rewind.place = .tape
        player.load(unreachable)
        #expect(player.isBehind && player.rewind.isRenewing)
        player.goLive()
        #expect(!player.isBehind && !player.rewind.isRenewing)
        #expect(player.directMaster == nil && player.playbackIntended)
        player.teardown()
    }

    /// As when a viewer goes back to the same sentence twice, which ends the first seek while the second is on its way.
    @Test func aSeekThatAnotherTookThePlaceOfEndsNothing() {
        let rewind = RewindState()
        let first = rewind.beginSeek(), second = rewind.beginSeek()
        let endedFirst = rewind.endSeek(first)
        #expect(!endedFirst && rewind.seek == second)
        let endedSecond = rewind.endSeek(second)
        #expect(endedSecond && rewind.seek == nil)
        let third = rewind.beginSeek()
        rewind.leave()
        let endedThird = rewind.endSeek(third)
        #expect(!endedThird && rewind.seek == nil)
    }

    @Test func twitchsPlayerStartingByItselfIsSentBackToItsPause() {
        let player = WebViewPlayer(workerBaseURL: URL(string: Self.nowhere)!)
        var last: VideoState?
        let watch = player.statePublisher.sink { last = $0 }
        player.loadChannel("lumenfox")
        player.pause()
        player.hear("playing")
        #expect(last == .loading && !player.playbackIntended)
        player.play()
        player.hear("playing")
        #expect(last == .playing)
        watch.cancel()
        player.teardown()
    }
}
