import Foundation
import Testing

@testable import Embr

struct TwitchPlaylistAddressTests {
    private let upstream = URL(string: "https://usher.ttvnw.net/api/v2/channel/hls/lumenfox.m3u8?sig=a%2Bb&token=%7B%22a%22%3A1%7D")!

    @Test func anAppleTVSeesTheAddressOfAPlaylist() {
        let address = TwitchPlaylistLoader.wrapped(upstream)
        #expect(address.scheme == TwitchPlaylistLoader.scheme)
        #expect(address.pathExtension == "m3u8")
    }

    @Test func theAddressLeadsBackToTwitchs() {
        #expect(TwitchPlaylistLoader.unwrapped(TwitchPlaylistLoader.wrapped(upstream)) == upstream)
    }
}
