import EmbrCore
import MidgarCore
import UIKit

/// Where the picture of a live stream is while it is back in the stream.
struct PastPlace {
    /// The moment on the picture, on the stream's clock.
    let moment: Double
    /// How many seconds behind live that is.
    let behind: Double
    let recording: RunningRecording?
}

/// Takes a channel's chat back with its picture. Half a minute back the viewer still takes part in the live chat; from a
/// minute on it gives away what they have not seen yet, so the list shows what was being written at the moment on the
/// picture, until the picture is nearly live again or the viewer asks for the live chat.
@MainActor
final class PastChatController {
    private static let pace: TimeInterval = 0.25
    /// The least time between two pages of the recording's chat, and how long to leave Twitch alone after it refused one.
    private static let betweenPages: TimeInterval = 0.25
    private static let afterRefusal: TimeInterval = 5

    private let chat: ChatViewController
    private let place: () -> PastPlace?
    private let goLive: () -> Void
    /// Told when the list begins or stops to show the past.
    var onPast: ((Bool) -> Void)?
    /// Told about the messages the list comes to while it shows the past.
    var onMessages: (([ChatMessage]) -> Void)?
    private let reader: RecordedChatReading
    private let settings: SettingsStore

    /// Whether the picture is far enough back that the chat goes with it.
    private(set) var isBack = false
    /// Whether the list shows the past.
    private var isPast = false
    private var following: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var readsAgainAt = Date.distantPast

    private var store: MessageStore { chat.viewModel.store }
    private var staysLive: Bool { settings.current.pastChatStaysLive == true }

    init(
        chat: ChatViewController,
        reader: RecordedChatReading = RecordedChatReader.current(),
        settings: SettingsStore = .shared,
        place: @escaping () -> PastPlace?,
        goLive: @escaping () -> Void
    ) {
        self.chat = chat
        self.reader = reader
        self.settings = settings
        self.place = place
        self.goLive = goLive
        chat.pastPill.onChoose = { [weak self] in self?.choose($0) }
        chat.pastPill.onGoLive = { [weak self] in self?.goLive() }
        chat.onReadsPastBack = { [weak self] in self?.readOlder() }
    }

    func stop() {
        following?.cancel()
        following = nil
        stopReading()
        isPast = false
        chat.showPast(nil)
        onPast?(false)
        Task { [store] in _ = await store.showLive() }
    }

    /// The picture moved. While it is back in the stream the chat follows it by itself.
    func update() {
        guard following == nil, lookWhereItIs() != nil else { return }
        following = Task { [weak self] in
            while let self, !Task.isCancelled, await self.follow() {
                try? await Task.sleep(for: .seconds(Self.pace))
            }
            if !Task.isCancelled { self?.following = nil }
        }
    }

    private func choose(_ shown: PastChatPill.Shown) {
        Haptics.selection()
        settings.update { $0.pastChatStaysLive = shown == .live ? true : nil }
        update()
    }

    private func lookWhereItIs() -> PastPlace? {
        let place = place()
        isBack = place.map { RewindChat.isBack(behind: $0.behind, was: isBack) } ?? false
        let shown: PastChatPill.Shown? = isBack ? (staysLive ? .live : .past) : nil
        if shown != chat.pastPill.shown { onPast?(shown == .past) }
        chat.showPast(shown)
        return isBack ? place : nil
    }

    /// Puts the list where the picture is. Returns whether the picture is still back in the stream.
    private func follow() async -> Bool {
        let place = lookWhereItIs()
        guard let place, !staysLive else {
            await leave()
            return place != nil
        }
        if !isPast { MidgarLog.info("chat goes back \(Int(place.behind)) s, \(place.recording == nil ? "from memory" : "with the recording's chat")", category: .chat) }
        isPast = true
        show(await store.showPast(at: place.moment + RewindChat.lead, recording: place.recording), recording: place.recording)
        return true
    }

    private func leave() async {
        guard isPast else { return }
        isPast = false
        stopReading()
        MidgarLog.info("chat is live again", category: .chat)
        if let snapshot = await store.showLive() { chat.viewModel.snapshotSubject.send(snapshot) }
    }

    private func show(_ step: MessageStore.PastStep, recording: RunningRecording?) {
        guard isPast else { return }
        if let snapshot = step.snapshot { chat.viewModel.snapshotSubject.send(snapshot) }
        if !step.arrived.isEmpty { onMessages?(step.arrived) }
        if step.jumped { stopReading() }
        guard let ask = step.ask, let recording, reading == nil, Date() >= readsAgainAt else { return }
        reading = Task { [weak self] in await self?.read(ask, of: recording) }
    }

    private func read(_ ask: PastChat.Ask, of recording: RunningRecording) async {
        let page: RecordedChatPage?
        do {
            page = try await reader.page(of: recording, at: ask.offset, channelID: await chat.viewModel.channelID)
        } catch {
            page = nil
            if !Task.isCancelled { MidgarLog.notice("chat of the recording at \(ask.offset) s not read: \(error)", category: .chat) }
        }
        guard !Task.isCancelled else { return }
        readsAgainAt = Date().addingTimeInterval(page == nil ? Self.afterRefusal : Self.betweenPages)
        let step = await store.take(page, for: ask)
        guard !Task.isCancelled else { return }
        reading = nil
        show(step, recording: recording)
    }

    private func stopReading() {
        reading?.cancel()
        reading = nil
    }

    private func readOlder() {
        guard isPast, reading == nil, let recording = place()?.recording else { return }
        Task { [weak self] in
            guard let self else { return }
            self.show(await self.store.showOlder(), recording: recording)
        }
    }
}
