import Combine
import EmbrCore
import MidgarCore
import UIKit

/// Offers the tick once: after the viewer wrote something the streamer could read aloud, on a stream whose language is
/// not on the device. It waits until they are done writing, so the card never comes between them and their keyboard.
@MainActor
final class AnswerOffer {
    private let watch: AnswerWatch
    private let listening: ListeningController
    private weak var chat: ChatViewController?
    private let streamer: String
    private let defaults: UserDefaults
    private var card: AnswerOfferCard?
    private var waiting: Task<Void, Never>?
    private var progress: AnyCancellable?

    private static let askedKey = "embr.answers.offered"
    /// How long the offer waits for the viewer to stop writing.
    private static let patience = 90

    init(watch: AnswerWatch, listening: ListeningController, chat: ChatViewController, streamer: String, defaults: UserDefaults = .standard) {
        self.watch = watch
        self.listening = listening
        self.chat = chat
        self.streamer = streamer
        self.defaults = defaults
        watch.onNeedsModel = { [weak self] _ in self?.ask() }
    }

    func stop() {
        waiting?.cancel()
        progress = nil
        chat?.showFootCard(nil)
        card = nil
    }

    private func ask() {
        guard !defaults.bool(forKey: Self.askedKey), card == nil, waiting == nil else { return }
        waiting = Task { [weak self] in
            for _ in 0 ..< Self.patience {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, let chat = self.chat else { return }
                guard chat.view.window != nil, !chat.isComposing, !chat.isPaused else { continue }
                self.show(on: chat)
                break
            }
            self?.waiting = nil
        }
    }

    private func show(on chat: ChatViewController) {
        defaults.set(true, forKey: Self.askedKey)
        let card = AnswerOfferCard(streamer: streamer)
        card.onNotNow = { [weak self] in self?.answer("not now") { $0.stop() } }
        card.onTurnOn = { [weak self] in self?.answer("turned on") { $0.turnOn() } }
        self.card = card
        chat.showFootCard(card)
        MidgarLog.info("read aloud: offered", category: .listening)
    }

    private func answer(_ word: String, _ act: (AnswerOffer) -> Void) {
        Haptics.selection()
        MidgarLog.info("read aloud: \(word)", category: .listening)
        act(self)
    }

    private func turnOn() {
        progress = listening.status
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.follow(status) }
        watch.allowModel()
    }

    private func follow(_ status: ListeningController.Status) {
        switch status {
        case .needsModel(let locale): card?.show(.getting(locale.identifier, 0))
        case .downloading(let locale, let share): card?.show(.getting(locale.identifier, share))
        case .failed: card?.show(.failed)
        case .starting, .listening, .unsure: finish()
        case .off, .languageUnknown, .unsupported, .untranslatable, .needsMobileData, .needsTranslation: break
        }
    }

    private func finish() {
        progress = nil
        card?.show(.ready)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            self?.stop()
        }
    }
}
