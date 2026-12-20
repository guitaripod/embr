import Foundation
import Testing
import EmbrCore
@testable import Embr

@MainActor
@Suite struct LiveAlertCenterTests {
    @Test func aCrowdNamesThreeAndCountsTheRest() {
        #expect(LiveAlertCenter.names(["a", "b"]) == ListFormatter.localizedString(byJoining: ["a", "b"]))
        let five = LiveAlertCenter.names(["a", "b", "c", "d", "e"])
        #expect(five.contains("2 more"))
        #expect(five.hasPrefix("a, b, c"))
    }

    @Test func everyChannelIsQuietUntilPickedAndKeptPerChannel() {
        let defaults = UserDefaults(suiteName: "live-alert-tests-\(UUID().uuidString)")!
        let center = LiveAlertCenter(defaults: defaults)
        #expect(center.mode == .picked)
        #expect(!center.isAlerting("1"))
        center.setAlerting("1", true)
        #expect(center.isAlerting("1"))
        #expect(!center.isAlerting("2"))
        #expect(center.pickedCount == 1)
        center.setAlerting("1", false)
        #expect(!center.isAlerting("1"))
        #expect(center.pickedCount == 0)
    }

    @Test func pickingAChannelWhileAlertsAreOffTurnsThemBackOn() {
        let defaults = UserDefaults(suiteName: "live-alert-tests-\(UUID().uuidString)")!
        let center = LiveAlertCenter(defaults: defaults)
        center.mode = .off
        center.setAlerting("1", true)
        #expect(center.mode == .picked)
        #expect(center.isAlerting("1"))
    }

    @Test func theOldSettingsMoveOverWithOffAndMutesKept() {
        let everyone = UserDefaults(suiteName: "live-alert-tests-\(UUID().uuidString)")!
        everyone.set("everyone", forKey: "embr.liveAlerts.mode")
        everyone.set(["7"], forKey: "embr.liveAlerts.muted")
        let moved = LiveAlertCenter(defaults: everyone)
        #expect(moved.mode == .picked)
        #expect(moved.choices == ["7": false])
        #expect(everyone.string(forKey: "embr.liveAlerts.mode") == nil)
        #expect(everyone.stringArray(forKey: "embr.liveAlerts.muted") == nil)
        moved.mode = .everyone
        #expect(!moved.isAlerting("7"))
        #expect(moved.isAlerting("8"))

        let off = UserDefaults(suiteName: "live-alert-tests-\(UUID().uuidString)")!
        off.set("off", forKey: "embr.liveAlerts.mode")
        #expect(LiveAlertCenter(defaults: off).mode == .off)
    }
}
