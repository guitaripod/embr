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

    @Test func muteIsKeptPerChannel() {
        let defaults = UserDefaults(suiteName: "live-alert-tests-\(UUID().uuidString)")!
        let center = LiveAlertCenter(defaults: defaults)
        #expect(center.mode == .everyone)
        center.setMuted("1", true)
        #expect(center.isMuted("1"))
        #expect(!center.isMuted("2"))
        center.setMuted("1", false)
        #expect(!center.isMuted("1"))
    }
}
