import UIKit
import Combine
import EmbrCore

/// Polls a channel's running poll and prediction while its page is open and publishes the latest. It asks Twitch's GQL
/// directly (`ChannelEventsGQL`), so a viewer costs the worker nothing while the page stays open, and asks the worker's
/// `/events/:login` only when Twitch cannot be reached. Best-effort: failures emit nothing rather than surfacing an error.
///
/// Most of the time a channel has no poll or prediction running, so the poller checks
/// slowly until one appears and quickly while one is live, keeping tallies fresh without
/// paying the fast rate for every minute of every stream. It stops entirely while the app
/// is in the background, where nothing it fetches could be seen.
@MainActor
final class ChannelEventsPoller {
    let events = CurrentValueSubject<ChannelEvents, Never>(.empty)

    private let login: String
    private let transport: HTTPTransport
    private let twitch: HTTPTransport?
    private let endpoints: WorkerEndpoints
    private let activeInterval: UInt64
    private let idleInterval: UInt64
    private var task: Task<Void, Never>?
    private var wanted = false
    private var lifecycle = Set<AnyCancellable>()

    init(
        login: String,
        transport: HTTPTransport = MidgarGatewayTransport.shared,
        twitch: HTTPTransport? = ChannelEventsPoller.defaultTwitchTransport,
        endpoints: WorkerEndpoints = WorkerEndpoints(baseURL: Configuration.current.workerBaseURL),
        activeIntervalSeconds: Double = 5,
        idleIntervalSeconds: Double = 15
    ) {
        self.login = login
        self.transport = transport
        self.twitch = twitch
        self.endpoints = endpoints
        self.activeInterval = UInt64(activeIntervalSeconds * 1_000_000_000)
        self.idleInterval = UInt64(idleIntervalSeconds * 1_000_000_000)
        observeLifecycle()
    }

    func start() {
        wanted = true
        resume()
    }

    func stop() {
        wanted = false
        pause()
    }

    private func observeLifecycle() {
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.pause() }
            }
            .store(in: &lifecycle)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            }
            .store(in: &lifecycle)
    }

    private func resume() {
        guard wanted, task == nil, UIApplication.shared.applicationState != .background else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(nanoseconds: self?.nextDelay ?? 15_000_000_000)
            }
        }
    }

    private func pause() {
        task?.cancel()
        task = nil
    }

    /// Slow while nothing runs or only a result is left, quick while a poll or prediction runs, and right after a clock
    /// runs out so the result arrives within a second or two of the end.
    private var nextDelay: UInt64 {
        let now = Date().timeIntervalSince1970
        guard let tally = EventTally.make(events.value, now: now), !tally.phase.isFinal else { return idleInterval }
        guard tally.phase == .open, tally.deadline > now else { return activeInterval }
        let untilEnd = UInt64(((tally.deadline - now) + 1.2) * 1_000_000_000)
        return min(activeInterval, max(1_000_000_000, untilEnd))
    }

    private func poll() async {
        if let decoded = await pollTwitch() {
            events.send(decoded)
            return
        }
        guard let response = try? await transport.send(endpoints.channelEvents(login: login)),
              response.isSuccess,
              let decoded = try? WorkerEndpoints.decodeChannelEvents(response.body) else { return }
        events.send(decoded)
    }

    private func pollTwitch() async -> ChannelEvents? {
        guard let twitch,
              let response = try? await twitch.send(ChannelEventsGQL.request(login: login)),
              response.isSuccess else { return nil }
        return try? ChannelEventsGQL.decode(response.body)
    }

    /// Twitch's GQL over the app's plain session; none in a DEBUG demo, whose events come from the demo worker.
    static var defaultTwitchTransport: HTTPTransport? {
        #if DEBUG
        if DemoWorld.isActive { return nil }
        #endif
        return URLSessionTransport.shared
    }

    deinit { task?.cancel() }
}
