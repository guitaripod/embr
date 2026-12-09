import Combine
import EmbrCore
import UIKit
import MidgarCore

/// The Clips room: a tape of what the channels someone follows posted since they last looked, in a
/// full-screen feed. The room owns the sweep and the order; the feed owns the players and the
/// gestures, and the two meet in a `ClipFeedViewController` presented as a child rather than as a
/// sheet, with the close button turned into the control for what the tape is ordered by.
@MainActor
final class ClipsViewController: UIViewController {
    private let model: ClipsFeedModel
    private let auth: AuthService
    private let images: ImageLoading

    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyView = EmptyStateView(
        symbol: "film.stack",
        message: String(localized: "No clips from the channels you follow yet.", comment: "Clips room, nothing to play")
    )
    private let signInView = EmptyStateView(
        symbol: "person.crop.circle.badge.exclamationmark",
        message: String(localized: "Sign in to see clips from the channels you follow.", comment: "Clips room, signed out")
    )
    private let failedView = EmptyStateView(
        symbol: "wifi.exclamationmark",
        message: String(localized: "Couldn't load clips — try again.", comment: "Clips room, load failed")
    )

    private var feed: ClipFeedViewController?
    private var feedMode: ClipFeedMode?
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    init(model: ClipsFeedModel = ClipsFeedModel(), auth: AuthService = .shared, images: ImageLoading = ImageLoader.shared) {
        self.model = model
        self.auth = auth
        self.images = images
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setUpStates()
        bind()
        setUpEmptyActions()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        guard !started else { return }
        started = true
        Task { [weak self] in await self?.model.start() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
    }

    /// The room has no list to scroll to the top: it goes back to the first clip of the tape.
    func scrollToTop() {
        feed?.restart()
    }

    #if DEBUG
    func showTrailerForScreenshot() {
        feed?.goToEndForScreenshot()
    }
    #endif

    func refresh() async {
        await model.sweep()
    }

    private func setUpStates() {
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.color = .white
        view.addSubview(loadingIndicator)
        for state in [emptyView, signInView, failedView] {
            state.translatesAutoresizingMaskIntoConstraints = false
            state.isHidden = true
            view.addSubview(state)
            NSLayoutConstraint.activate([
                state.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
                state.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
                state.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func setUpEmptyActions() {
        signInView.setAction(
            title: String(localized: "Connect Twitch", comment: "Clips room, sign in button"),
            footnote: String(localized: "Clips come from the channels you follow.", comment: "Clips room, sign in footnote")
        ) { [weak self] in self?.connectTwitch() }
        emptyView.setAction(
            title: String(localized: "Find channels", comment: "Clips room, go to Top"),
            footnote: nil
        ) { [weak self] in
            (self?.tabBarController as? RootTabBarController)?.select(.top)
        }
        failedView.onRetry = { [weak self] in
            Task { [weak self] in await self?.model.sweep() }
        }
    }

    private func bind() {
        model.stateSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated { self?.show(state) }
            }
            .store(in: &cancellables)
        model.tapeSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tape in
                MainActor.assumeIsolated { self?.adopt(tape) }
            }
            .store(in: &cancellables)
    }

    private func show(_ state: ClipsFeedModel.State) {
        let ready = state == .ready
        loadingIndicator.isHidden = ready
        if state == .loading { loadingIndicator.startAnimating() } else { loadingIndicator.stopAnimating() }
        if !ready { feed?.view.isHidden = true }
        signInView.isHidden = state != .signedOut
        failedView.isHidden = state != .failed
        if ready {
            let empty = model.tape.isEmpty
            emptyView.isHidden = !empty
            feed?.view.isHidden = empty
            if feed == nil, !empty { showFeed(model.tape) }
        } else {
            emptyView.isHidden = true
        }
        if state == .signedOut {
            MidgarLog.info("clips room: signed out", category: .playback)
        }
    }

    /// A tape only replaces the feed when the order changed: a sweep that grows the pool while the
    /// viewer is watching appends through the pager instead of tearing the player down.
    private func adopt(_ tape: [Clip]) {
        guard !tape.isEmpty, feed != nil, feedMode != model.mode else { return }
        showFeed(tape)
    }

    private func showFeed(_ tape: [Clip]) {
        guard !tape.isEmpty else {
            show(.ready)
            return
        }
        feed?.willMove(toParent: nil)
        feed?.view.removeFromSuperview()
        feed?.removeFromParent()
        let feed = makeFeed(tape)
        self.feed = feed
        feedMode = model.mode
        addChild(feed)
        feed.view.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(feed.view, at: 0)
        NSLayoutConstraint.activate([
            feed.view.topAnchor.constraint(equalTo: view.topAnchor),
            feed.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            feed.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            feed.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        feed.didMove(toParent: self)
        emptyView.isHidden = true
        MidgarLog.info(
            "clips room: \(tape.count) on the tape in \(model.mode.rawValue), \(model.newCount) unseen, \(model.channelCount) channels",
            category: .playback)
    }

    private func makeFeed(_ tape: [Clip]) -> ClipFeedViewController {
        let chrome = ClipRoomChrome(
            mode: model.mode,
            freshness: freshnessLine(),
            onMode: { [weak self] mode in self?.model.setMode(mode) },
            trailer: trailer()
        )
        let feed = ClipFeedViewController(
            clips: tape,
            startIndex: 0,
            pager: ClipsPager(model: model),
            images: images,
            room: chrome
        )
        feed.onShown = { [weak self] clip in
            guard let self else { return }
            Task { [weak self] in
                await self?.model.markShown(clip, watched: clip.duration, completed: clip.duration > 0)
            }
        }
        return feed
    }

    /// The end of the tape, where the feed stops rather than serving the same forty clips again.
    private func trailer() -> ClipFeedTrailer {
        ClipFeedTrailer(
            title: String(localized: "You're caught up", comment: "Clips room, end of the tape"),
            message: String(
                localized: "\(model.tape.count) clips from \(model.channelCount) channels you follow.",
                comment: "Clips room, end of the tape summary"),
            actions: [
                (String(localized: "Catch up on what I missed", comment: "Clips room, switch to catch up"), { [weak self] in
                    self?.model.setMode(.catchUp)
                }),
                (String(localized: "Back to the top", comment: "Clips room, replay the tape"), { [weak self] in
                    self?.feed?.restart()
                })
            ]
        )
    }

    private func freshnessLine() -> String? {
        let count = model.newCount
        guard count > 0 else { return nil }
        return String(localized: "\(count) new since you last looked", comment: "Clips room, how many clips are new")
    }

    private func connectTwitch() {
        guard let anchor = view.window else { return }
        signInView.setActionEnabled(false)
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.auth.login(presentationAnchor: anchor)
                self.signInView.setActionEnabled(true)
                await self.model.start()
            } catch APIError.cancelled {
                self.signInView.setActionEnabled(true)
            } catch {
                MidgarLog.notice("clips room login failed: \(error)", category: .auth)
                self.signInView.setActionEnabled(true)
            }
        }
    }
}

/// The tape's page supplier: asks the model for the next sweep of channels and hands back only the
/// clips the feed has not already queued.
@MainActor
final class ClipsPager: ClipPaging {
    private weak var model: ClipsFeedModel?

    init(model: ClipsFeedModel) {
        self.model = model
    }

    var hasMore: Bool { model?.hasMore ?? false }

    func next() async -> [Clip] {
        await model?.page() ?? []
    }
}
