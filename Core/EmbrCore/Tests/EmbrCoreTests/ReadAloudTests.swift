import Testing
@testable import EmbrCore

@Suite("Messages read aloud")
struct ReadAloudTests {
    private func answer(_ id: String, _ from: Double, own: Bool = false) -> AnswerQueue.Answer {
        AnswerQueue.Answer(messageID: id, moment: ReadAloud(from: from, to: from + 2), isOwn: own)
    }

    @Test("An answer waits until the picture reaches its first word")
    func waitsForPicture() {
        var queue = AnswerQueue()
        queue.add(answer("later", 120))
        queue.add(answer("sooner", 110, own: true))
        #expect(queue.reached(by: 109.9).isEmpty)
        #expect(queue.reached(by: 110).map(\.messageID) == ["sooner"])
        #expect(queue.reached(by: 118).isEmpty)
        #expect(queue.reached(by: 125).map(\.messageID) == ["later"])
        #expect(queue.isEmpty)
    }

    @Test("A message counts once, and several come in the order they were read")
    func onceAndInOrder() {
        var queue = AnswerQueue()
        for (id, at) in [("c", 30.0), ("a", 10.0), ("b", 20.0), ("a", 12.0)] { queue.add(answer(id, at)) }
        #expect(queue.reached(by: 40).map(\.messageID) == ["a", "b", "c"])
    }

    @Test("Notice is given only while there is time to listen for it")
    func notice() {
        let moment = ReadAloud(from: 100, to: 103)
        #expect(AnswerQueue.givesNotice(moment, picture: 95))
        #expect(!AnswerQueue.givesNotice(moment, picture: 99.5))
        #expect(!AnswerQueue.givesNotice(moment, picture: 101))
    }

    @Test("Going far back lets the waiting answers go")
    func farBack() {
        var queue = AnswerQueue()
        queue.add(answer("old", 5000))
        #expect(queue.reached(by: 100).isEmpty)
        #expect(queue.isEmpty)
    }

    @Test("Bots are known however their name is written")
    func bots() {
        #expect(ChatBots.contains("Nightbot"))
        #expect(!ChatBots.contains("nightowl"))
    }

    @Test("A question and its reading are one match a few seconds ahead of the picture, in three languages", arguments: [
        ("en-US", "which shield would you take for a first run?", "Which shield would you take for a first run?"),
        ("es-ES", "se puede hacer con pescado en vez de carne?", "¿Se puede hacer con pescado en vez de carne?"),
        ("ja-JP", "今日のお茶は何度で入れましたか", "今日のお茶は何度で入れましたか。")
    ])
    func demoQuestions(language: String, written: String, said: String) {
        var matcher = SpokenMatcher(language: language)
        #expect(matcher.canRecognise(written))
        matcher.add(message: "own", text: written, at: 100)
        #expect(matcher.hear("...", from: 101, to: 104).isEmpty)
        let matches = matcher.hear(said, from: 108, to: 111)
        #expect(matches.map(\.messageID) == ["own"])
        #expect(matches.first.map { $0.from >= 107.9 && $0.to <= 111 } == true)
    }
}
