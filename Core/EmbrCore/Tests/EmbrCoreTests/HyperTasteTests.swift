import Foundation
import Testing
@testable import EmbrCore

@Suite("Hyper taste")
struct HyperTasteTests {
    private var helsinki: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Helsinki")!
        return calendar
    }

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    @Test("A day is the viewer's own, midnight to midnight")
    func dayKey() {
        #expect(HyperTasteDay(date("2026-12-18T21:59:00Z"), calendar: helsinki).key == "2026-12-18")
        #expect(HyperTasteDay(date("2026-12-18T22:00:00Z"), calendar: helsinki).key == "2026-12-19")
    }

    @Test("A taste spent today waits for tomorrow, whichever copy remembers it")
    func availability() {
        let now = date("2026-12-18T12:00:00Z")
        let today = HyperTasteDay(key: "2026-12-18")
        let yesterday = HyperTasteDay(key: "2026-12-17")
        #expect(HyperTasteDay.isAvailable(spent: [nil, nil], now: now, calendar: helsinki))
        #expect(HyperTasteDay.isAvailable(spent: [yesterday, nil], now: now, calendar: helsinki))
        #expect(!HyperTasteDay.isAvailable(spent: [today, nil], now: now, calendar: helsinki))
        #expect(!HyperTasteDay.isAvailable(spent: [yesterday, today], now: now, calendar: helsinki))
        #expect(HyperTasteDay.isAvailable(spent: [today], now: date("2026-12-18T22:30:00Z"), calendar: helsinki))
    }

    @Test("The taste asks the worker without a purchase proof")
    func tasteRequest() throws {
        let endpoints = WorkerEndpoints(baseURL: URL(string: "https://worker.example.com")!)
        let request = endpoints.playbackLive(login: "shroud", hyper: .taste)
        #expect(request.method == .post)
        let body = try TwitchJSON.decode(WorkerAPI.HyperPlaybackRequest.self, from: try #require(request.body))
        #expect(body.taste == true)
        #expect(body.signedTransaction == nil)
        let json = String(decoding: try #require(request.body), as: UTF8.self)
        #expect(!json.contains("signedTransaction"))
    }
}
