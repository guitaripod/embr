import Foundation
import Testing
import UIKit
import UserNotifications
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

    @Test func theSubtitleSaysWhatIsKnown() {
        #expect(LiveAlertCenter.subtitle(for: alert(game: "Chess", viewers: 0)) == "Chess")
        #expect(LiveAlertCenter.subtitle(for: alert(game: "", viewers: 0)).isEmpty)
        #expect(LiveAlertCenter.subtitle(for: alert(game: "Chess", viewers: 12)).hasPrefix("Chess\u{A0}· 12"))
    }

    @Test(arguments: 1...4) func aCrowdsFacesCoverThePictureOnce(count: Int) {
        let size = CGSize(width: 100, height: 100)
        let cells = NoticeAvatar.crowdCells(count, in: size)
        #expect(cells.count == count)
        #expect(cells.reduce(0) { $0 + $1.width * $1.height } == size.width * size.height)
        #expect(cells.allSatisfy { CGRect(origin: .zero, size: size).contains($0) })
    }

    @Test func aDressedNotificationKeepsItsStackAndItsWords() {
        let content = UNMutableNotificationContent()
        content.title = "Lumen is live"
        content.subtitle = "Chess"
        content.body = "Endgames"
        content.threadIdentifier = NoticeAvatar.liveThread
        content.userInfo = ["channelID": "1"]
        let face = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 30)).image { $0.fill(CGRect(x: 0, y: 0, width: 30, height: 30)) }
        let dressed = NoticeAvatar.dress(content, senderID: "1", avatar: face, stream: nil)
        #expect(dressed.threadIdentifier == NoticeAvatar.liveThread)
        #expect(dressed.title == "Lumen is live")
        #expect(dressed.body == "Endgames")
        #expect(dressed.userInfo["channelID"] as? String == "1")
        #expect(NoticeAvatar.showsSenders || dressed.attachments.count == 1)
    }

    private func alert(game: String, viewers: Int) -> LiveAlert {
        LiveAlert(id: "a", kind: .live, channelID: "1", login: "a", name: "A", streamID: "s", title: "t", gameName: game, startedAt: Date(), at: Date(), viewerCount: viewers, thumbnailURLTemplate: "")
    }
}
