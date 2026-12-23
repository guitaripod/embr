import EmbrCore
import Foundation
import Testing

@testable import Embr

/// What gets on the tape a live stream is gone back in, from whatever reads the stream's playlists.
struct TapeDeckTests {
    private static let began = Date().timeIntervalSince1970 - 60
    private static func quality(_ name: String, _ bandwidth: Int, isAudioOnly: Bool = false) -> StreamQuality {
        StreamQuality(name: name, url: URL(string: "https://video.example/\(name).m3u8")!, bandwidth: bandwidth, isAudioOnly: isAudioOnly)
    }

    private let large = quality("480p", 1_400_000), small = quality("160p", 230_000)
    private let sound = quality("audio_only", 160_000, isAudioOnly: true)
    private let deck = TapeDeck()

    /// Fourteen pieces of two seconds, the last of them `newest` seconds after the stream began.
    private func playlist(upTo newest: Int) -> String {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let pieces = stride(from: newest - 28, to: newest, by: 2).map { at in
            "#EXT-X-PROGRAM-DATE-TIME:\(dates.string(from: Date(timeIntervalSince1970: Self.began + Double(at))))\n#EXTINF:2.000,live\n\(at).ts"
        }
        return "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXT-X-MEDIA-SEQUENCE:\(newest)\n" + pieces.joined(separator: "\n") + "\n"
    }

    private func reached() throws -> Double { try #require(deck.stretch).upperBound - Self.began }

    @Test func soundAloneNeverGetsOnTheTape() throws {
        deck.learn([large, small, sound])
        deck.note(playlist(upTo: 30), from: large.url)
        for newest in stride(from: 32, through: 50, by: 2) { deck.note(playlist(upTo: newest), from: sound.url) }
        #expect(deck.quality == "480p")
        #expect(abs(try reached() - 30) < 0.01)
    }

    @Test func aStreamGoesOnUntilTwitchClosesItsPlaylist() {
        #expect(!deck.isGoingOn)
        deck.learn([large, small, sound])
        deck.note(playlist(upTo: 30), from: large.url)
        #expect(deck.isGoingOn)
        deck.note(playlist(upTo: 32) + "#EXT-X-ENDLIST\n", from: large.url)
        #expect(!deck.isGoingOn)
        deck.note(playlist(upTo: 34), from: large.url)
        #expect(deck.isGoingOn)
        deck.note(playlist(upTo: 34) + "#EXT-X-ENDLIST\n", from: sound.url)
        #expect(!deck.isGoingOn)
    }

    @Test func soundAloneTellsWhetherTheStreamGoesOn() {
        deck.learn([large, small, sound])
        deck.note(playlist(upTo: 30), from: sound.url)
        #expect(deck.isGoingOn)
        #expect(deck.stretch == nil)
        deck.note(playlist(upTo: 32) + "#EXT-X-ENDLIST\n", from: sound.url)
        #expect(!deck.isGoingOn)
    }

    @Test func aListenersTapeGoesOnInTheSmallestPicture() throws {
        deck.learn([large, small, sound])
        deck.note(playlist(upTo: 30), from: large.url)
        deck.follow(small)
        deck.note(playlist(upTo: 32), from: small.url)
        #expect(deck.quality == "160p")
        #expect(abs(try reached() - 32) < 0.01)
        deck.follow(large)
        deck.note(playlist(upTo: 34), from: large.url)
        #expect(deck.quality == "480p")
    }
}
