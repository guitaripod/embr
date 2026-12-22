import Foundation
import Testing
@testable import EmbrCore

struct PastChatTests {
    /// A stream's whole chat and Twitch's way of handing its recording's part out: about 56 at a time, a quarter of them
    /// from before the second asked for, each filed 0.7 to 1.7 seconds before it was written.
    private struct Stream {
        let recording: RunningRecording
        let all: [ChatMessage]

        init(seed: UInt64, length: Double, perSecond: Double) {
            var random = Seeded(seed)
            recording = RunningRecording(id: "1", createdAt: Date(timeIntervalSince1970: 1_797_900_000))
            var at = 1.0
            var made: [ChatMessage] = []
            while at < length {
                let busy = Int(at / 90) % 3 == 0 ? 4.0 : 1.0
                at += -log(max(random.unit(), 1e-6)) / (perSecond * busy)
                made.append(Self.message(made.count, at: recording.createdAt.addingTimeInterval((at * 1000).rounded() / 1000)))
            }
            all = made
        }

        static func message(_ number: Int, at date: Date) -> ChatMessage {
            ChatMessage(id: "m\(number)", channelID: "c", timestamp: date, author: ChatUser(id: "u\(number % 7)", login: "u", displayName: "U"), fragments: [.text("line \(number)")])
        }

        /// Twitch files a message 0.7 to 1.7 seconds before it was written, so a second begins 0.7 seconds after its number.
        func page(at offset: Int, now: Double) -> RecordedChatPage {
            let zero = recording.createdAt.timeIntervalSince1970
            let there = all.countWritten(through: now - 2)
            let first = all.countWritten(through: (zero + Double(offset) + 0.7).nextDown)
            guard first < there else {
                let tail = zero + Double(offset) <= now + 10 ? 14 : 0
                return RecordedChatPage(messages: Array(all[max(0, there - tail)..<there]), hasEarlier: tail < there, hasLater: false)
            }
            let from = max(0, first - 15), to = min(there, first + 41)
            return RecordedChatPage(messages: Array(all[from..<to]), hasEarlier: from > 0, hasLater: to < there)
        }

        func isInOrder(_ ids: [String]) -> Bool {
            let numbers = ids.compactMap { Int($0.dropFirst()) }
            return zip(numbers, numbers.dropFirst()).allSatisfy { $0 < $1 }
        }

        func shown(through moment: Double) -> ArraySlice<ChatMessage> { all.prefix(all.countWritten(through: moment)) }
    }

    private struct Seeded {
        var state: UInt64
        init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next() -> UInt64 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return state
        }
        mutating func unit() -> Double { Double(next() % 1_000_000) / 1_000_000 }
        mutating func pick(_ range: ClosedRange<Double>) -> Double { range.lowerBound + unit() * (range.upperBound - range.lowerBound) }
    }

    /// The list as the store keeps it.
    private struct List {
        var ids: [String] = []
        mutating func take(_ change: PastChat.Change) {
            if change.restarts { ids = [] }
            ids = change.older.map(\.id) + ids + change.newer.map(\.id)
        }
    }

    /// Fifteen a second comes in bursts of sixty, more than Twitch hands out of one second, so only there may a line be missing.
    @Test("Wherever the viewer goes back to, the list ends in exactly what had been written by then", arguments: [(0.05, 5400), (0.6, 5400), (4, 2400), (15, 1200)] as [(Double, Double)])
    func followsAnywhere(perSecond: Double, length: Double) {
        let stream = Stream(seed: 5, length: length, perSecond: perSecond)
        let zero = stream.recording.createdAt.timeIntervalSince1970
        for seed in 1...6 {
            var random = Seeded(UInt64(seed) &* 77)
            let opened = zero + random.pick(length * 0.6 ... length * 0.8)
            let heard = max(0, stream.all.countWritten(through: opened) - 100)
            var now = opened + 90
            var moment = zero + random.pick(5 ... length * 0.7)
            var chat = PastChat()
            var list = List()
            var pages = 0, misses = 0
            for step in 0..<160 {
                if step % 20 == 19 { moment = random.unit() < 0.4 ? moment - 10 : zero + random.pick(1 ... now - zero - 45) }
                chat.move(to: moment, recording: stream.recording)
                if random.unit() < 0.05 { chat.wantOlder() }
                let memory = stream.all[heard..<stream.all.countWritten(through: now)]
                if let change = chat.change(memory: memory) { list.take(change) }
                var asks = 0
                while asks < 60, let ask = chat.missing(memoryFrom: memory.first?.written) {
                    chat.take(stream.page(at: ask.offset, now: now), for: ask, now: now)
                    if let change = chat.change(memory: memory) { list.take(change) }
                    asks += 1
                }
                pages += asks
                let truth = stream.shown(through: moment).suffix(40).map(\.id)
                let shown = Array(list.ids.suffix(truth.count))
                let isRight = perSecond < 15 ? shown == truth : stream.isInOrder(list.ids) && truth.suffix(30).contains(shown.last ?? "")
                if asks == 60 || !isRight || Set(list.ids).count != list.ids.count { misses += 1 }
                now += 0.5
                moment += 0.5
            }
            #expect(misses == 0, "walk \(seed)")
            #expect(pages < 110, "\(pages) pages in 80 seconds and 8 jumps")
        }
    }

    @Test("Without a recording the list has what this device heard itself, and is empty before that")
    func goesBackInMemory() throws {
        let stream = Stream(seed: 9, length: 600, perSecond: 1)
        let zero = stream.recording.createdAt.timeIntervalSince1970
        let memory = stream.all[stream.all.countWritten(through: zero + 300)...]
        var chat = PastChat()
        chat.move(to: zero + 420, recording: nil)
        #expect(chat.change(memory: memory)?.newer.map(\.id) == memory.filter { $0.written <= zero + 420 }.suffix(PastChat.opening).map(\.id))
        #expect(chat.missing(memoryFrom: memory.first?.written) == nil)
        chat.move(to: zero + 200, recording: nil)
        #expect(chat.change(memory: memory) == PastChat.Change(restarts: true))
        #expect(chat.missing(memoryFrom: memory.first?.written) == nil)
    }

    @Test("When Twitch does not answer the list has what this device heard itself")
    func goesWithoutTheRecording() throws {
        let stream = Stream(seed: 9, length: 600, perSecond: 1)
        let zero = stream.recording.createdAt.timeIntervalSince1970
        let memory = stream.all[stream.all.countWritten(through: zero + 300)...]
        var chat = PastChat()
        chat.move(to: zero + 200, recording: stream.recording)
        #expect(chat.change(memory: memory) == nil)
        #expect(chat.missing(memoryFrom: memory.first?.written) != nil)
        chat.goWithout()
        #expect(chat.change(memory: memory) == PastChat.Change(restarts: true))
        var shown: [ChatMessage] = []
        for step in 1...260 {
            chat.move(to: zero + 200 + Double(step) / 2, recording: stream.recording)
            shown += chat.change(memory: memory)?.newer ?? []
        }
        #expect(shown.map(\.id) == memory.filter { $0.written <= zero + 330 }.map(\.id))
    }

    @Test("A picture that goes on while its page is on the way has not jumped")
    func tellsAJump() {
        let stream = Stream(seed: 9, length: 600, perSecond: 1)
        let zero = stream.recording.createdAt.timeIntervalSince1970
        var chat = PastChat()
        let jumps = [400, 400.25, 200, 203, 213].map { chat.move(to: zero + $0, recording: stream.recording) }
        #expect(jumps == [true, false, true, false, true])
        #expect(!chat.hasBegun)
    }

    @Test("Messages that arrived out of order each show once")
    func takesArrivalsOutOfOrder() {
        let stream = Stream(seed: 3, length: 300, perSecond: 2)
        let zero = stream.recording.createdAt.timeIntervalSince1970
        var random = Seeded(4)
        let memory = stream.all.map { ($0, $0.written + random.pick(0...3)) }.sorted { $0.1 < $1.1 }.map(\.0)
        var chat = PastChat()
        var shown: [String] = []
        for step in 0..<500 {
            chat.move(to: zero + 10 + Double(step) / 2, recording: nil)
            guard let change = chat.change(memory: memory) else { continue }
            shown = change.restarts ? change.newer.map(\.id) : change.older.map(\.id) + shown + change.newer.map(\.id)
        }
        #expect(Set(shown).count == shown.count)
        #expect(Set(shown) == Set(stream.shown(through: zero + 10 + 249.5).map(\.id)))
    }
}
