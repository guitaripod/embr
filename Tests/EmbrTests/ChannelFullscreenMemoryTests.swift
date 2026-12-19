import Foundation
import Testing

@testable import Embr

@MainActor
@Suite struct ChannelFullscreenMemoryTests {
    private func freshDefaults() -> UserDefaults {
        let name = "ChannelFullscreenMemoryTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func overlaySetup() -> FullscreenSetup {
        var settings = Settings.default
        settings.fullscreenChat = FullscreenChatLayout.glass.rawValue
        settings.overlayChatOpacity = OverlayChatBackdrop.half.rawValue
        settings.overlayChatSide = OverlayChatEdge.leading.rawValue
        settings.overlayChatHidden = true
        settings.overlayChatComposer = false
        settings.overlayChatWidthPoints = 312
        return FullscreenSetup(settings)
    }

    @Test func aSetupCarriesEveryFullScreenOptionAndNothingElse() {
        var other = Settings.default
        other.theme = .dark
        other.chatOnly = true
        let applied = overlaySetup().applied(to: other)
        #expect(applied.fullscreenChat == "glass")
        #expect(applied.overlayChatBackdrop == .half)
        #expect(applied.overlayChatEdge == .leading)
        #expect(applied.overlayChatHiddenEnabled)
        #expect(!applied.overlayChatComposerShown)
        #expect(applied.overlayChatWidthPoint == 312)
        #expect(applied.theme == .dark)
        #expect(applied.chatOnly == true)
        #expect(FullscreenSetup(applied) == overlaySetup())
    }

    @Test func aChannelGetsBackWhatItWasLeftWithAcrossLaunches() {
        let defaults = freshDefaults()
        let memory = ChannelFullscreenMemory(defaults: defaults)
        memory.remember(overlaySetup(), for: "123")
        #expect(memory.setup(for: "456") == nil)
        let relaunched = ChannelFullscreenMemory(defaults: defaults)
        #expect(relaunched.setup(for: "123") == overlaySetup())
        #expect(relaunched.count == 1)
    }

    @Test func rememberingAgainReplacesAndForgettingRemoves() {
        let defaults = freshDefaults()
        let memory = ChannelFullscreenMemory(defaults: defaults)
        memory.remember(overlaySetup(), for: "123")
        var page = Settings.default
        page.fullscreenChat = FullscreenChatLayout.page.rawValue
        memory.remember(FullscreenSetup(page), for: "123")
        #expect(memory.count == 1)
        #expect(memory.setup(for: "123")?.layout == "page")
        memory.forget("123")
        #expect(memory.setup(for: "123") == nil)
        #expect(ChannelFullscreenMemory(defaults: defaults).count == 0)
        memory.remember(overlaySetup(), for: "1")
        memory.forgetAll()
        #expect(ChannelFullscreenMemory(defaults: defaults).count == 0)
    }

    @Test func theLeastRecentlyChangedChannelsGoPastTheLimit() {
        let memory = ChannelFullscreenMemory(defaults: freshDefaults())
        for index in 0...ChannelFullscreenMemory.limit {
            memory.remember(overlaySetup(), for: "\(index)")
        }
        #expect(memory.count == ChannelFullscreenMemory.limit)
        #expect(memory.setup(for: "0") == nil)
        #expect(memory.setup(for: "1") != nil)
        #expect(memory.setup(for: "\(ChannelFullscreenMemory.limit)") != nil)
    }

    @Test func theSwitchIsOnUntilTheViewerTurnsItOff() {
        var settings = Settings.default
        #expect(settings.remembersFullscreenPerChannelEnabled)
        settings.remembersFullscreenPerChannel = false
        #expect(!settings.remembersFullscreenPerChannelEnabled)
    }
}
