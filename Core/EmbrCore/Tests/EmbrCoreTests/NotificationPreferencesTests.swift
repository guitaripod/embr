import Foundation
import Testing
@testable import EmbrCore

@Suite struct NotificationPreferencesTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Helsinki")!
        return calendar
    }()

    func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: hour, minute: minute))!
    }

    func stream(_ user: String, game: String = "1", startedAt: Date, viewers: Int = 100) -> LiveStream {
        LiveStream(
            id: "s-\(user)", userID: user, userLogin: user, userName: user, gameID: game, gameName: "Game \(game)",
            title: "", viewerCount: viewers, startedAt: startedAt, language: "en", thumbnailURLTemplate: ""
        )
    }

    @Test func quietHoursRunPastMidnight() {
        let preferences = NotificationPreferences(quietHours: true, quietStart: 23 * 60, quietEnd: 8 * 60)
        #expect(preferences.isQuiet(at: at(23), calendar: calendar))
        #expect(preferences.isQuiet(at: at(3, 30), calendar: calendar))
        #expect(preferences.isQuiet(at: at(7, 59), calendar: calendar))
        #expect(!preferences.isQuiet(at: at(8), calendar: calendar))
        #expect(!preferences.isQuiet(at: at(22, 59), calendar: calendar))
    }

    @Test func quietHoursWithinOneDay() {
        let preferences = NotificationPreferences(quietHours: true, quietStart: 9 * 60, quietEnd: 17 * 60)
        #expect(preferences.isQuiet(at: at(9), calendar: calendar))
        #expect(!preferences.isQuiet(at: at(17), calendar: calendar))
        #expect(!preferences.isQuiet(at: at(8, 59), calendar: calendar))
    }

    @Test func quietHoursOffOrSameStartAndEnd() {
        #expect(!NotificationPreferences(quietHours: false).isQuiet(at: at(3), calendar: calendar))
        #expect(NotificationPreferences(quietHours: true, quietStart: 600, quietEnd: 600).isQuiet(at: at(15), calendar: calendar))
    }

    @Test func soundPlaysOnlyWhenOnAndNotQuiet() {
        #expect(NotificationPreferences().plays(at: at(3), calendar: calendar))
        #expect(!NotificationPreferences(sound: false).plays(at: at(12), calendar: calendar))
        #expect(!NotificationPreferences(quietHours: true).plays(at: at(3), calendar: calendar))
    }

    @Test func olderSavedPreferencesKeepTheDefaultsForWhatTheyLack() throws {
        let decoded = try JSONDecoder().decode(NotificationPreferences.self, from: Data(#"{"sound":false,"quietStart":-60}"#.utf8))
        #expect(!decoded.sound)
        #expect(decoded.streamPicture && decoded.categoryChanges && decoded.groupsCrowds && decoded.whispers)
        #expect(decoded.quietStart == 23 * 60)
    }

    @Test func categoryChangesCanBeTurnedOff() {
        let start = at(12)
        let alert = LiveAlert.category(stream("a", game: "2", startedAt: start), from: "Game 1", at: start)
        #expect(LiveAlertPlan.notes(for: [alert], mode: .everyone, favorites: ["a"], choices: [:], now: start).count == 1)
        #expect(LiveAlertPlan.notes(for: [alert], mode: .everyone, favorites: ["a"], choices: [:], preferences: NotificationPreferences(categoryChanges: false), now: start).isEmpty)
    }

    @Test func aCrowdArrivesOneByOneWhenNotGrouped() {
        let start = at(12)
        let alerts = (0..<6).map { LiveAlert.live(stream("c\($0)", startedAt: start, viewers: $0)) }
        let notes = LiveAlertPlan.notes(for: alerts, mode: .everyone, favorites: [], choices: [:], preferences: NotificationPreferences(groupsCrowds: false), now: start)
        #expect(notes.count == 6)
        #expect(notes.allSatisfy { if case .single = $0 { true } else { false } })
    }
}
