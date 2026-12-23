import Combine
import EmbrCore
import Foundation
import MidgarCore
import UIKit

/// Marks the chat messages the streamer reads aloud, each as the picture reaches it, and tells the viewer a few seconds
/// ahead when it is their own: the device hears the stream before its viewer does. While subtitles are on every message
/// is looked for. Otherwise the page listens for a minute after the viewer wrote something long enough to be recognised,
/// and only when that needs no download and no paid data.
@MainActor
final class AnswerWatch {
    enum Own: Equatable {
        /// The streamer is about to read the viewer's message.
        case coming(ReadAloud)
        /// The picture reached the reading.
        case read(ReadAloud)
    }

    /// Told about the viewer's own messages.
    var onOwn: ((Own) -> Void)?
    /// Told when the viewer wrote something the page could listen for if the spoken language's model were here.
    var onNeedsModel: ((Locale) -> Void)?

    private let chat: ChatViewModel
    private let listening: ListeningController
    private let store: SettingsStore
    private let looks: SubtitleLookStore
    private let viewer: String?
    private let streamer: String
    /// Where a message lies on the stream's own clock.
    private let clock: (ChatMessage) -> Double
    private let finder = AnswerFinder()
    private var queue = AnswerQueue()
    /// The viewer's messages that may still be read.
    private var pending = Set<String>()
    /// The reading the viewer was told about ahead of time, so they are told once.
    private var announced: ReadAloud?
    private(set) var isBringingModel = false
    private var timer: Timer?
    private var ending: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    /// How long after a message the page listens for it: the 45 seconds a streamer may take, and the time a word needs
    /// to be written down.
    private static let patience: TimeInterval = 60

    init(
        chat: ChatViewModel, listening: ListeningController, viewer: String?, streamer: String, store: SettingsStore = .shared,
        looks: SubtitleLookStore = .shared, clock: @escaping (ChatMessage) -> Double = { $0.timestamp.timeIntervalSince1970 }
    ) {
        self.chat = chat
        self.listening = listening
        self.store = store
        self.looks = looks
        self.viewer = viewer?.lowercased()
        self.streamer = streamer.lowercased()
        self.clock = clock
        chat.arrivalsSubject
            .sink { [weak self] messages in self?.arrived(messages) }
            .store(in: &cancellables)
        listening.listener.clauses
            .sink { [weak self] clause in self?.heard(clause) }
            .store(in: &cancellables)
        listening.status
            .removeDuplicates()
            .sink { [weak self] status in self?.statusChanged(to: status) }
            .store(in: &cancellables)
        store.changes
            .filter { !$0.subtitlePreferences.marksAnswers }
            .sink { [weak self] _ in self?.switchedOff() }
            .store(in: &cancellables)
        looks.changes
            .compactMap { [weak self] in self?.sign }
            .removeDuplicates()
            .sink { [weak self] sign in self?.chat.setReadAloudMark(sign) }
            .store(in: &cancellables)
    }

    /// The sign messages read aloud carry, which goes with the look of the subtitles.
    private var sign: SubtitleLook.Mark { looks.look(for: listening.page).mark }

    func stop() {
        cancellables = []
        timer?.invalidate()
        timer = nil
        queue.removeAll()
        endListening()
    }

    /// The viewer said yes to the download the page needs to hear their messages being read. The page listens for a
    /// minute once it is here, however long that takes.
    func allowModel() {
        isBringingModel = true
        ending?.cancel()
        listening.need(.answers, true)
        listening.allowModel()
    }

    private var isOn: Bool { store.current.subtitlePreferences.marksAnswers }

    private func switchedOff() {
        queue.removeAll()
        endListening()
    }

    /// Whether a message is one a streamer may answer: not their own, a bot's or a removed one.
    static func isAnswerable(_ message: ChatMessage, streamer: String) -> Bool {
        let login = message.author.login.lowercased()
        return message.moderation == .visible && login != streamer && !ChatBots.contains(login)
    }

    private func arrived(_ messages: [ChatMessage]) {
        guard isOn else { return }
        let readable = messages.filter { Self.isAnswerable($0, streamer: streamer) }
        for message in readable where viewer != nil && message.author.login.lowercased() == viewer { expect(message) }
        guard !readable.isEmpty, listening.isNeeded else { return }
        note(readable)
    }

    private func note(_ messages: [ChatMessage]) {
        let sent = messages.map { AnswerFinder.Sent(message: $0, at: clock($0)) }
        let catalog = chat.catalog
        Task { [finder] in await finder.note(sent, catalog: catalog) }
    }

    /// Listens for the viewer's own message, when it is one that can be recognised.
    private func expect(_ message: ChatMessage) {
        guard let language = listening.spokenLanguage else { return }
        let catalog = chat.catalog
        Task { [weak self, finder] in
            guard await finder.canRecognise(message, catalog: catalog, in: language), let self, self.isOn else { return }
            self.pending.insert(message.id)
            self.listening.need(.answers, true)
            self.note([message])
            self.endListeningLater()
        }
    }

    private func endListeningLater(after seconds: TimeInterval = AnswerWatch.patience) {
        guard !isBringingModel else { return }
        ending?.cancel()
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.endListening()
        }
    }

    private func endListening() {
        ending?.cancel()
        ending = nil
        isBringingModel = false
        pending = []
        listening.need(.answers, false)
    }

    private func statusChanged(to status: ListeningController.Status) {
        if case .downloading = status, listening.needs(.answers) {
            isBringingModel = true
            ending?.cancel()
        } else if isBringingModel, status == .listening || status == .failed {
            isBringingModel = false
            endListeningLater()
        }
        guard case .needsModel(let locale) = status, !isBringingModel, listening.needs(.answers), !listening.needs(.subtitles) else { return }
        onNeedsModel?(locale)
    }

    private func heard(_ clause: SpokenClause) {
        guard isOn, let language = listening.listener.languages?.spoken.identifier else { return }
        Task { [weak self, finder] in
            let matches = await finder.hear(clause, in: language)
            if !matches.isEmpty { self?.found(matches) }
        }
    }

    private func found(_ matches: [SpokenMatcher.Match]) {
        let picture = listening.page?.pictureTime
        for match in matches {
            let moment = ReadAloud(from: match.from, to: match.to)
            let isOwn = pending.remove(match.messageID) != nil
            if isOwn { MidgarSignals.noteFeature("read_aloud") }
            queue.add(AnswerQueue.Answer(messageID: match.messageID, moment: moment, isOwn: isOwn))
            let lead = picture.map { moment.from - $0 } ?? 0
            MidgarLog.info(String(format: "read aloud: %@ message, %.0f%% of its words, %.1f s ahead", isOwn ? "the viewer's" : "a", match.share * 100, lead), category: .listening)
            if isOwn, let picture, AnswerQueue.givesNotice(moment, picture: picture) {
                announced = moment
                buzz()
                onOwn?(.coming(moment))
            }
            if isOwn, pending.isEmpty { endListeningLater(after: max(4, moment.to - (picture ?? moment.to) + 4)) }
        }
        followPicture()
    }

    /// Marks what the picture has reached, and looks again ten times a second while anything waits.
    private func followPicture() {
        guard let page = listening.page else { return stop() }
        if let picture = page.pictureTime { mark(queue.reached(by: picture)) }
        if queue.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.followPicture() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func mark(_ answers: [AnswerQueue.Answer]) {
        guard !answers.isEmpty else { return }
        let sign = sign
        chat.markReadAloud(Dictionary(answers.map { ($0.messageID, $0.moment.marked(with: sign)) }, uniquingKeysWith: { first, _ in first }))
        for answer in answers where answer.isOwn {
            if answer.moment != announced { buzz() }
            onOwn?(.read(answer.moment))
        }
    }

    private func buzz() {
        guard store.current.subtitlePreferences.buzzesForAnswers, UIApplication.shared.applicationState == .active else { return }
        Haptics.notify(.success)
    }
}
