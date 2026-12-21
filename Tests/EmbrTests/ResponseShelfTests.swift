import Foundation
import Testing
import EmbrCore
@testable import Embr

@Suite struct ResponseShelfTests {
    private func shelf(cap: Int = 1 << 20) -> (ResponseShelf, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)", isDirectory: true)
        return (ResponseShelf(directory: directory, byteCap: cap), directory)
    }

    private func request(_ path: String, token: String = "a", body: String? = nil) -> HTTPRequest {
        HTTPRequest(method: body == nil ? .get : .post, url: URL(string: "https://example.com/\(path)")!, headers: ["Authorization": "Bearer \(token)"], body: body.map { Data($0.utf8) })
    }

    @Test func keepsAnAnswerByRequestWithoutItsCredentials() async {
        let (shelf, directory) = shelf()
        defer { try? FileManager.default.removeItem(at: directory) }
        await shelf.keep(Data("game".utf8), for: request("games", token: "first"))
        #expect(await shelf.body(for: request("games", token: "second"), maxAge: .day) == Data("game".utf8))
        #expect(await shelf.body(for: request("games", token: "first", body: "other"), maxAge: .day) == nil)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let written = files.compactMap { try? String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8) }
        #expect(!files.joined().contains("first") && written == ["game"])
    }

    @Test func refusesAnAnswerOlderThanTheAskAllows() async {
        let (shelf, directory) = shelf()
        defer { try? FileManager.default.removeItem(at: directory) }
        await shelf.keep(Data("steam".utf8), for: request("steam"))
        #expect(await shelf.body(for: request("steam"), maxAge: .day, now: Date().addingTimeInterval(.day + 60)) == nil)
        #expect(await shelf.body(for: request("steam"), maxAge: .week, now: Date().addingTimeInterval(.day + 60)) != nil)
        #expect(await shelf.body(for: request("steam"), maxAge: .week * 52, now: Date().addingTimeInterval(.month + 60)) == nil)
    }

    @Test func pruneDropsTheExpiredThenTheLeastRecentlyReadToFitTheCap() async {
        let (shelf, directory) = shelf(cap: 2500)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["a", "b", "c"] { await shelf.keep(Data(repeating: 1, count: 1000), for: request(name)) }
        let later = Date().addingTimeInterval(60)
        _ = await shelf.body(for: request("a"), maxAge: .day, now: later)
        _ = await shelf.body(for: request("c"), maxAge: .day, now: later)
        await shelf.prune(now: later)
        #expect(await shelf.body(for: request("a"), maxAge: .day) != nil)
        #expect(await shelf.body(for: request("b"), maxAge: .day) == nil)
        #expect(await shelf.body(for: request("c"), maxAge: .day) != nil)
        await shelf.prune(now: Date().addingTimeInterval(.month + 60))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).isEmpty)
    }

    @Test func turnsAwayTooLargeAnAnswer() async {
        let (shelf, directory) = shelf()
        defer { try? FileManager.default.removeItem(at: directory) }
        await shelf.keep(Data(repeating: 0, count: ResponseShelf.largestAnswer + 1), for: request("huge"))
        #expect(await shelf.body(for: request("huge"), maxAge: .day) == nil)
    }
}
