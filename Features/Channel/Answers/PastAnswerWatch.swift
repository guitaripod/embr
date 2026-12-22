import EmbrCore
import Foundation
import MidgarCore

/// Marks the messages the streamer reads aloud in a chat that is played back with its picture: a past broadcast's, or a
/// live stream's while its viewer is back in it. What is said is written down ahead of the picture, but the messages it
/// answers come with the picture, so a line is compared once the picture is there. It listens for nothing by itself:
/// messages are marked while subtitles or the list of what was said have the page listening.
@MainActor
final class PastAnswerWatch {
    private let chat: ChatViewModel
    private let listening: ListeningController
    private let store: SettingsStore
    private let looks: SubtitleLookStore
    private let streamer: String
    /// Where a message lies on the page's own clock.
    private let clock: (ChatMessage) -> Double
    private let finder = AnswerFinder()
    private var queue = AnswerQueue()
    private var following: Task<Void, Never>?
    /// Messages the finder has not been told about.
    private var fresh: [AnswerFinder.Sent] = []
    var waiting: Int { fresh.count }
    /// Up to where the last look came.
    private var looked: Double?
    /// Lines before this were passed over, as the viewer jumped here.
    private var since = 0.0
    private var compared = Set<SpokenLine.ID>()

    private static let pace: Duration = .milliseconds(250)
    /// A line is compared this long before the picture gets to it, so a message read over several lines is known by its
    /// first. A replayed chat is about four seconds ahead of its picture, so what a line can answer is there by then.
    private static let notice = 3.5
    /// The picture moves less than this between two looks, unless it jumped.
    private static let stride = 4.0
    /// A line written down this long after the picture passed it is still compared.
    private static let patience = 20.0

    init(
        chat: ChatViewModel, listening: ListeningController, streamer: String, store: SettingsStore = .shared,
        looks: SubtitleLookStore = .shared, clock: @escaping (ChatMessage) -> Double = { $0.timestamp.timeIntervalSince1970 }
    ) {
        self.chat = chat
        self.listening = listening
        self.streamer = streamer.lowercased()
        self.store = store
        self.looks = looks
        self.clock = clock
    }

    func stop() {
        following?.cancel()
        following = nil
        fresh = []
        queue.removeAll()
        looked = nil
    }

    /// The chat came to these messages.
    func take(_ messages: [ChatMessage]) {
        guard store.current.subtitlePreferences.marksAnswers, listening.isNeeded else { return }
        fresh += messages
            .filter { AnswerWatch.isAnswerable($0, streamer: streamer) }
            .map { AnswerFinder.Sent(message: $0, at: clock($0)) }
        guard following == nil, !fresh.isEmpty else { return }
        following = Task { [weak self] in
            while let self, !Task.isCancelled, await self.follow() { try? await Task.sleep(for: Self.pace) }
            if !Task.isCancelled { self?.stop() }
        }
    }

    /// Compares the lines the picture came to and marks the messages it has reached. False once nobody listens any more.
    private func follow() async -> Bool {
        guard listening.isNeeded, let page = listening.page else { return false }
        let sent = fresh
        fresh = []
        await finder.note(sent, catalog: chat.catalog)
        guard let picture = page.pictureTime, let language = listening.listener.languages?.spoken.identifier else { return true }
        for line in lines(at: picture) {
            compared.insert(line.id)
            for match in await finder.hear(SpokenClause(text: line.spoken, from: line.from, to: line.to), in: language) {
                queue.add(AnswerQueue.Answer(messageID: match.messageID, moment: ReadAloud(from: match.from, to: match.to), isOwn: false))
                MidgarLog.info(String(format: "read aloud: a message in the replay, %.0f%% of its words", match.share * 100), category: .listening)
            }
        }
        let sign = looks.look(for: page).mark
        let reached = queue.reached(by: picture)
        if !reached.isEmpty {
            chat.markReadAloud(Dictionary(reached.map { ($0.messageID, $0.moment.marked(with: sign)) }, uniquingKeysWith: { first, _ in first }))
        }
        return true
    }

    /// What was said up to the picture and not compared yet. After a jump the comparing begins there.
    private func lines(at picture: Double) -> [SpokenLine] {
        let until = picture + Self.notice
        if looked.map({ until < $0 - 1 || until > $0 + Self.stride }) ?? true {
            queue.removeAll()
            compared = []
            since = picture - 1
        }
        looked = until
        let recent = Array(listening.listener.ledger.lines(until: until).reversed().prefix { $0.from > max(since, picture - Self.patience) })
        compared.formIntersection(recent.map(\.id))
        return recent.filter { !compared.contains($0.id) }.reversed()
    }
}
