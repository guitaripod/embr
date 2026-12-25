import Combine
import EmbrCore
import UIKit

/// The newest lines of the chat a floating player took along from its page, and while the picture is back in the stream
/// the ones that were being written at the moment on it.
@MainActor
final class FloatingChatFeed {
    static let lines = 6
    /// The least time between two looks, so the lines of a busy chat come to rest and can be read before the next ones push
    /// them up.
    private static let rest = Duration.milliseconds(600)

    let chat: ChatViewModel
    var onLines: (([ChatMessage]) -> Void)?

    private let place: () -> PastPlace?
    private let settings: SettingsStore
    private var isBack = false
    private var reading: Task<Void, Never>?
    private var readsAgain = false
    private var timer: Timer?
    private var arrivals: AnyCancellable?

    init(chat: ChatViewModel, settings: SettingsStore = .shared, place: @escaping () -> PastPlace?) {
        self.chat = chat
        self.settings = settings
        self.place = place
        arrivals = chat.snapshotSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.read() } }
        followPicture()
        read()
    }

    isolated deinit {
        timer?.invalidate()
        reading?.cancel()
    }

    /// Looks once a second whether the picture went back, since then its chat moves on without anything arriving.
    private func followPicture() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let wasBack = self.isBack
                if self.moment != nil || wasBack { self.read() }
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private var moment: Double? {
        let place = place()
        isBack = place.map { RewindChat.isBack(behind: $0.behind, was: isBack) } ?? false
        guard isBack, settings.current.pastChatStaysLive != true else { return nil }
        return place.map { $0.moment + RewindChat.lead }
    }

    private func read() {
        guard reading == nil else {
            readsAgain = true
            return
        }
        let moment = moment
        reading = Task { [weak self, store = chat.store] in
            let lines = await store.newest(Self.lines, by: moment)
            guard !Task.isCancelled else { return }
            self?.onLines?(lines)
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
            self?.finishReading()
        }
    }

    private func finishReading() {
        reading = nil
        guard readsAgain else { return }
        readsAgain = false
        read()
    }
}
