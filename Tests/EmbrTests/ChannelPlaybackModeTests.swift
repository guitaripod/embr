import Foundation
import Testing

@testable import Embr

struct ChannelPlaybackModeTests {
    private static let livingRoom = ExternalRoute(deviceName: "Living Room")

    @Test func chatOnlyStopsAStreamPlayingOnThePhone() {
        let mode = ChannelPlaybackMode(chatOnly: true)
        #expect(!mode.streamPlays)
        #expect(!mode.showsVideo)
        #expect(!mode.showsMiniPlayer)
    }

    @Test func chatOnlyKeepsATVPlayingAndShowsTheMiniPlayer() {
        var mode = ChannelPlaybackMode(chatOnly: true)
        mode.setExternalRoute(Self.livingRoom, onSmallPage: false)
        #expect(mode.streamPlays)
        #expect(!mode.showsVideo)
        #expect(mode.showsMiniPlayer)
    }

    @Test func aTVWithTheVideoShowingNeedsNoMiniPlayer() {
        var mode = ChannelPlaybackMode()
        mode.setExternalRoute(Self.livingRoom, onSmallPage: false)
        #expect(mode.streamPlays)
        #expect(mode.showsVideo)
        #expect(!mode.showsMiniPlayer)
    }

    @Test func aTVLeavesAPhonesPageToChatForAsLongAsItPlays() {
        var mode = ChannelPlaybackMode()
        mode.setExternalRoute(Self.livingRoom, onSmallPage: true)
        #expect(mode.showsChatAlone && mode.showsMiniPlayer && mode.streamPlays && !mode.showsVideo)
        #expect(!mode.chatOnly, "it is not the viewer's choice, so it is not kept")
        mode.setExternalRoute(nil, onSmallPage: true)
        #expect(mode.showsVideo && !mode.showsMiniPlayer)
    }

    @Test func thePlayerComesBackOnAPhoneWhileTheTVPlaysAndStays() {
        var mode = ChannelPlaybackMode()
        mode.setExternalRoute(Self.livingRoom, onSmallPage: true)
        let isAboutThisPage = mode.setChatAloneOnTV(false)
        #expect(isAboutThisPage && mode.showsVideo && !mode.showsMiniPlayer)
        mode.setExternalRoute(ExternalRoute(deviceName: "Bedroom"), onSmallPage: true)
        #expect(mode.showsVideo, "another TV changes nothing about what the viewer asked for")
    }

    @Test func chatOnlyStaysTheViewersLastingChoice() {
        var mode = ChannelPlaybackMode(chatOnly: true)
        let onThePhone = mode.setChatAloneOnTV(false)
        mode.setExternalRoute(Self.livingRoom, onSmallPage: true)
        let onTheTV = mode.setChatAloneOnTV(false)
        #expect(!onThePhone && !onTheTV && mode.showsChatAlone)
    }

    @Test func audioOnlyShowsTheMiniPlayerInPlaceOfTheVideo() {
        let mode = ChannelPlaybackMode(audioOnly: true)
        #expect(mode.streamPlays)
        #expect(!mode.showsVideo)
        #expect(mode.showsMiniPlayer)
    }

    @Test func soundAlonePlaysInPlaceOfChatOnlyAndThePictureComesBackFromIt() {
        var mode = ChannelPlaybackMode(chatOnly: true)
        mode.setAudioOnly(true)
        #expect(mode.streamPlays && mode.showsMiniPlayer && !mode.showsVideo)
        mode.setAudioOnly(false)
        #expect(mode.streamPlays && mode.showsVideo)
    }

    @Test func theRouteNamesTheTVOrSaysAnotherScreen() {
        #expect(Self.livingRoom.playingOnText == "Playing on Living Room")
        #expect(ExternalRoute(deviceName: nil).playingOnText == "Playing on another screen")
        #expect(ExternalRoute(deviceName: "").playingOnText == "Playing on another screen")
    }
}
