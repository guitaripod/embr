import EmbrCore
import Testing
import UIKit

@testable import Embr

/// Settings › Video › Floating Player: what is kept, what it does to a stream that is left, and what the page offers.
@MainActor
@Suite(.serialized) struct FloatingSettingsTests {
    private func freshDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "FloatingSettingsTests-\(UUID().uuidString)"))
    }

    @Test func aPlayerLeftFoldedBeforeThereWereSettingsStaysSmall() throws {
        let defaults = try freshDefaults()
        defaults.set(true, forKey: "floatingPlayer.folded")
        #expect(SettingsStore(defaults: defaults).current.leavingStream == .small)
        #expect(defaults.object(forKey: "floatingPlayer.folded") == nil)
        #expect(SettingsStore(defaults: defaults).current.leavingStream == .small)
    }

    @Test func everythingIsKeptAndGoesBackToHowItCame() throws {
        let defaults = try freshDefaults(), store = SettingsStore(defaults: defaults)
        #expect(store.current.floatsAsStandard && store.current.leavingStream == .withChat && store.current.floatingChatLines == 3)
        store.update {
            $0.leavingStream = .stop
            $0.floatingChatLines = 5
            $0.floatingPlayerRisesEnabled = true
            $0.floatingWindowOpening = .small
            $0.floatingChat = .beside
        }
        store.flush()
        var kept = SettingsStore(defaults: defaults).current
        #expect(kept == store.current && !kept.floatsAsStandard)
        kept.floatAsStandard()
        #expect(kept == .default)
        kept.floatingPlayerLines = 40
        #expect(kept.floatingChatLines == 6)
    }

    @Test func aLowRoomGetsAsManyLinesAsLeaveThePlayerOpen() {
        func shape(_ lines: Int) -> FloatingPlayerShape { FloatingPlayerShape(width: 378, chat: CGFloat(lines) * 27) }
        var dock = FloatingPlayerDock(width: 378, base: 62, room: shape(4).open + FloatingPlayerShape.roomAbove)
        #expect(dock.fitting(6, shape: shape) == shape(4))
        #expect(dock.fitting(2, shape: shape) == shape(2))
        dock.room = 100
        #expect(dock.fitting(6, shape: shape) == shape(6))
    }

    @Test func theWindowOpensAsTheViewerChose() throws {
        let defaults = try freshDefaults(), store = SettingsStore(defaults: defaults), size = FloatingWindowSize(defaults: defaults, store: store)
        size.rested(at: CGSize(width: 397, height: 149), afterOpeningWide: true)
        size.rested(at: CGSize(width: 212, height: 212), afterOpeningWide: false)
        #expect(!size.opensWide)
        store.update { $0.floatingWindowOpening = .wide }
        #expect(size.opensWide)
        size.rested(at: CGSize(width: 397, height: 149), afterOpeningWide: false)
        store.update { $0.floatingWindowOpening = .small }
        #expect(!size.opensWide)
    }

    @Test func thePageOffersOnlyWhatTheChoiceHasAUseFor() throws {
        let store = SettingsStore(defaults: try freshDefaults()), settings = SettingsViewController(store: store)
        func ids() -> [String] { settings.floatingSections().flatMap(\.items).map(\.id) }
        #expect(ids() == ["floating.demo", "leavingStream", "floatingPlayerLines", "floatingPlayerRises", "pictureInPictureChat", "floatingWindow"])
        store.update { $0.leavingStream = .small }
        #expect(!ids().contains("floatingPlayerLines") && ids().contains("floatingPlayerRises"))
        store.update { ($0.leavingStream, $0.floatingChat) = (.stop, .off) }
        #expect(ids() == ["floating.demo", "leavingStream", "pictureInPictureChat", "floating.standard"])
    }

    @Test func aStreamLeftByAViewerWhoWantsItToStopStops() throws {
        let store = SettingsStore.shared, before = store.current
        defer { store.update { $0 = before } }
        PlaybackSession.shared.stop()
        let page = ChannelViewController(channel: ChannelInfo(
            id: "6784940198", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "",
            title: "Glass Foundry", language: "en", tags: [], isLive: true
        ))
        page.loadViewIfNeeded()
        let video = try #require(page.player)
        store.update { $0.leavingStream = .stop }
        #expect(!page.handOffPlayback())
        #expect(PlaybackSession.shared.player == nil && page.player === video)
        video.teardownPlayerIfNeeded()
    }
}
