import EmbrCore
import Foundation
import Testing

@testable import Embr

/// The listener without a speech engine: what it makes of a stream Twitch does not give and of a line nobody can
/// translate, and which languages the app keeps.
@MainActor
struct StreamListenerTests {
    /// Fails at everything, as a model that was taken off the device does.
    private final class NoTranslator: LineTranslating {
        func translate(_ clause: String) async -> String? { nil }
        func breakOff() async {}
    }

    /// Takes its time, and gives nothing when it is cut off.
    private final class SlowTranslator: LineTranslating {
        func translate(_ clause: String) async -> String? {
            try? await Task.sleep(for: .seconds(20))
            return Task.isCancelled ? nil : clause
        }

        func breakOff() async {}
    }

    private static let languages = StreamListener.Languages(spoken: Locale(identifier: "es_MX"), read: nil)
    private static let source = StreamListener.Source(master: URL(string: "https://video.example/master.m3u8")!, isLive: false)

    /// A listener whose requests Twitch answers with `codes` in turn and then with a master that has no track of sound
    /// alone, and how often it asked.
    private func listener(refusedWith codes: [Int]) -> (listener: StreamListener, asked: LockedBox<Int>) {
        let asked = LockedBox(0)
        let listener = StreamListener(session: GatewayStub.session { _ in
            asked.value += 1
            let isRefused = asked.value <= codes.count
            return (isRefused ? codes[asked.value - 1] : 200, [:], Data("#EXTM3U\n".utf8))
        })
        listener.listen(to: Self.source, in: Self.languages)
        return (listener, asked)
    }

    private func waitWhile(_ holds: () -> Bool) async {
        for _ in 0 ..< 300 where holds() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @available(iOS 26.0, *)
    @Test func aStreamTwitchDoesNotGiveAtOnceIsAskedForAgain() async {
        let (listener, asked) = listener(refusedWith: [503])
        await waitWhile { asked.value < 1 }
        #expect(listener.phase.value == .starting)
        await waitWhile { listener.phase.value == .starting }
        #expect(listener.phase.value == .failed && asked.value == 2 && !listener.isListening)
    }

    @available(iOS 26.0, *)
    @Test func aStreamWithNoSoundOfItsOwnIsGivenUpAtOnce() async {
        let (listener, asked) = listener(refusedWith: [])
        await waitWhile { listener.phase.value == .starting }
        #expect(listener.phase.value == .failed && asked.value == 1 && !listener.isListening)
    }

    /// Nobody is left waiting for words, and a viewer who asks for them has them looked for at once.
    @available(iOS 26.0, *)
    @Test func aStreamThatStaysAwayIsSaidToHaveStoppedWhileItIsAskedForAgain() async {
        let (listener, asked) = listener(refusedWith: [503, 503])
        await waitWhile { listener.phase.value == .starting }
        #expect(listener.phase.value == .failed && asked.value == 2 && listener.isListening)
        listener.listen(to: Self.source, in: Self.languages)
        #expect(listener.phase.value == .starting)
        await waitWhile { listener.phase.value == .starting }
        #expect(asked.value == 3 && !listener.isListening)
    }

    /// The sound of a line that was cut off comes again, so it is not kept in the streamer's words.
    @Test func aLineCutOffWhileItIsTranslatedIsLeftToBeHeardAgain() async {
        let listener = StreamListener()
        listener.makeTranslator = { _, _ in SlowTranslator() }
        listener.pose([], in: Self.languages)
        listener.read(in: Locale.Language(identifier: "en"))
        let writing = Task { await listener.write(SpokenClause(text: "hoy vamos a jugar", from: 10, to: 12), run: listener.run) }
        try? await Task.sleep(for: .milliseconds(50))
        writing.cancel()
        await writing.value
        #expect(listener.ledger.lines.isEmpty)
        listener.stop()
    }

    @Test func aLineNobodyCanTranslateIsReadAsItWasSpoken() async {
        let listener = StreamListener()
        listener.makeTranslator = { _, _ in NoTranslator() }
        listener.pose([], in: Self.languages)
        listener.read(in: Locale.Language(identifier: "en"))
        var lines: [SpokenLine] = []
        let watch = listener.lines.sink { lines.append($0) }
        await listener.write(SpokenClause(text: "hoy vamos a jugar", from: 10, to: 12), run: listener.run)
        #expect(lines.map { $0.text(in: "en") } == ["hoy vamos a jugar"] && lines.first?.translation == nil)
        watch.cancel()
        listener.stop()
    }

    @Test func theLanguageUsedLongestAgoMakesRoom() throws {
        let name = "StreamListenerTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let languages = ListeningLanguages(defaults: defaults)
        let held = ["es_MX", "ja_JP", "fr_FR"].map(Locale.init(identifier:))
        held.forEach(languages.noteUse)
        #expect(languages.usedLongestAgo(of: held) == held[0])
        languages.noteUse(of: held[0])
        #expect(languages.usedLongestAgo(of: held) == held[1])
        let unused = Locale(identifier: "ko_KR")
        #expect(languages.usedLongestAgo(of: [unused] + held) == unused)
    }
}
