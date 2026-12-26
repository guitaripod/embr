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
    /// Caught up is an achievement, not a failure: this state says which order is finished and
    /// offers the next real thing to do, where nothing is left to retry.
    private let caughtUpView = EmptyStateView(symbol: "checkmark.circle", message: "")
    /// The room still searching its follow list, which is neither an ending nor a failure and so
    /// borrows neither the checkmark nor the warning sign.
    private let lookingView = EmptyStateView(symbol: "magnifyingglass", message: "")

    private var feed: ClipFeedViewController?
    private var feedMode: ClipFeedMode?
    private var feedGeneration = 0
    /// Whether the room has taken the tab bar away, so every state change does not animate it again.
    private var roomBarHidden: Bool?
    private var appliedRoomBarHidden: Bool?
    private var isOnScreen = false
    private var holdsPlaybackForGate = false
    private var caughtUpAction: CaughtUpAction?
    private var loadingCenter: NSLayoutConstraint!
    private var cancellables = Set<AnyCancellable>()
    private var started = false

    /// What the caught-up button offers, which decides its title and whether it exists at all.
    private enum CaughtUpAction: Equatable {
        case lookThrough(Int)
        case replay
        case nothing
    }

    private var emptyStates: [EmptyStateView] { [emptyView, signInView, failedView, caughtUpView, lookingView] }

    init(model: ClipsFeedModel = ClipsFeedModel(), auth: AuthService = .shared, images: ImageLoading = ImageLoader.shared) {
        self.model = model
        self.auth = auth
        self.images = images
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var childForStatusBarHidden: UIViewController? { feed }
    override var childForStatusBarStyle: UIViewController? { feed }
    override var childForHomeIndicatorAutoHidden: UIViewController? { feed }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setUpStates()
        bind()
        setUpEmptyActions()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isOnScreen = true
        navigationController?.setNavigationBarHidden(true, animated: animated)
        setRoomBarHidden(!model.tape.isEmpty, animated: animated)
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        guard !started else { return }
        started = true
        Task { [weak self] in await self?.model.start() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setRoomBarHidden(false, animated: animated)
        isOnScreen = false
        roomBarHidden = nil
        revealNavigationBarOnLeaving(animated: animated)
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    /// The tab bar belongs to every other room, so it leaves only while a tape is playing. An empty
    /// Clips room that hid it too was a room with no way out: the only exit lives in the feed's own
    /// bar, and that bar goes away with the feed. A tape that arrives while the room is off screen
    /// waits for the next visit rather than hiding the bar of the room the viewer is looking at.
    private func setRoomBarHidden(_ hidden: Bool, animated: Bool) {
        roomBarHidden = hidden
        guard isOnScreen, appliedRoomBarHidden != hidden else { return }
        appliedRoomBarHidden = hidden
        (tabBarController as? RootTabBarController)?.setClipsRoomBarHidden(hidden, animated: animated)
    }

    /// The room has no list to scroll to the top: it goes back to the first clip of the tape.
    func scrollToTop() {
        feed?.restart()
    }

    /// The tape playing in the room, for the menu bar's playback commands while Clips is the room in front.
    var visibleFeed: ClipFeedViewController? {
        guard let feed, feed.isViewLoaded, feed.view.window != nil else { return nil }
        return feed
    }

    /// Freezes the tape before the gate closes, so the exit's frames belong to the Metal surface rather than to a
    /// feed that is still decoding and relaying out the window.
    func prepareForExit() {
        feed?.prepareForExit()
    }

    /// Puts the tape on its poster while the entry gate is on screen, so the player layer leaves the compositor and
    /// the gate can hold its own frame rate. The feed releases itself when the gate has finished.
    func holdForGate() {
        holdsPlaybackForGate = true
        model.holdFill()
        feed?.holdForGate()
    }

    func releaseForGate() {
        holdsPlaybackForGate = false
        feed?.releaseForGate()
        model.releaseFill()
    }

    /// Loads the stored tape and starts the first clips' URLs before the room is opened, so the first clip is ready
    /// when the gate opens instead of resolving under it.
    func prewarm() {
        #if DEBUG
        if ScreenshotHarness.isPosing, ScreenshotRouter.option("Prewarm") == nil { return }
        #endif
        Task { [weak self] in await self?.model.prewarm() }
    }

    #if DEBUG
    func showTrailerForScreenshot() {
        feed?.goToEndForScreenshot()
    }

    func showModeForScreenshot(_ mode: ClipFeedMode) {
        model.setMode(mode)
    }

    func runSwipeLoopForScreenshot(count: Int, interval: TimeInterval) {
        feed?.runSwipeLoopForScreenshot(count: count, interval: interval)
    }

    /// Opens the channel of the clip on screen the way its name does, for a capture of the way out.
    func openChannelForScreenshot() {
        guard let clip = feed?.currentClip, let link = model.link(for: clip.broadcasterID) else { return }
        openChannel(link)
    }

    /// Poses the room with nothing fetched, for a capture of its empty state.
    func poseEmptyForScreenshot() {
        model.poseEmptyForScreenshot()
    }

    /// Poses the room caught up on this order, for a capture of its end-of-the-tape state.
    func poseCaughtUpForScreenshot() {
        model.poseCaughtUpForScreenshot()
    }

    /// Opens the player's settings sheet over the tape, for a capture of what the player lets the viewer change.
    func showPlayerSettingsForScreenshot() {
        feed?.presentPlayerSettings()
    }
    #endif

    func refresh() async {
        await model.sweep()
    }

    private func setUpStates() {
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.color = .white
        view.addSubview(loadingIndicator)
        for state in emptyStates {
            state.overrideUserInterfaceStyle = .dark
            state.translatesAutoresizingMaskIntoConstraints = false
            state.isHidden = true
            view.addSubview(state)
            NSLayoutConstraint.activate([
                state.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
                state.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
                state.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
            ])
        }
        loadingCenter = loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingCenter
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
        model.moreSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.feed?.topUp() }
            }
            .store(in: &cancellables)
        model.linksSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.feed?.refreshChannelLinks()
                    self?.feed?.updateTrailer()
                }
            }
            .store(in: &cancellables)
    }

    private func show(_ state: ClipsFeedModel.State) {
        switch state {
        case .signedOut:
            showOnly(signInView)
        case .failed:
            showOnly(failedView)
        case .idle, .loading:
            guard model.tape.isEmpty else {
                showTape()
                return
            }
            showThinking()
        case .ready, .checking:
            guard model.tape.isEmpty else {
                showTape()
                return
            }
            showEmptyForOrder()
        }
    }

    /// Shows one answer to "why is there nothing to watch" and hides every other: two explanations
    /// at once read as a bug, and a spinner over a failure reads as still working.
    private func showOnly(_ stateView: EmptyStateView, loading: Bool = false) {
        hideEmptyLayer()
        feed?.view.isHidden = true
        stateView.isHidden = false
        setRoomBarHidden(false, animated: true)
        guard loading else { return }
        loadingIndicator.isHidden = false
        loadingIndicator.startAnimating()
    }

    /// The first load, with nothing to say yet: the room shows it is working and nothing else.
    private func showThinking() {
        hideEmptyLayer()
        feed?.view.isHidden = true
        setRoomBarHidden(false, animated: true)
        loadingIndicator.isHidden = false
        loadingIndicator.startAnimating()
    }

    /// The tape has something to play: every explanation and the spinner go away, and the feed is
    /// built the first time around.
    private func showTape() {
        hideEmptyLayer()
        setRoomBarHidden(true, animated: true)
        guard let feed else {
            showFeed(model.tape)
            return
        }
        feed.view.isHidden = false
        feed.updateTrailer()
    }

    /// Hides everything that answers "why is there nothing to watch", and parks the spinner back
    /// on the centre line for the next state that needs it.
    private func hideEmptyLayer() {
        for state in emptyStates { state.isHidden = true }
        loadingIndicator.stopAnimating()
        loadingIndicator.isHidden = true
        placeSpinnerBelowCopy(false)
    }

    /// Drops the spinner under the caught-up copy while a fill is still running, where the room
    /// reads as working instead of as two states stacked on one centre line.
    private func placeSpinnerBelowCopy(_ belowCopy: Bool) {
        loadingCenter.constant = belowCopy ? 88 : 0
    }

    /// The order has nothing to play, and why is the whole message: caught up is an achievement
    /// with a next step, a fill still running is the room working with the spinner to show it, and
    /// a failed fill is the only one that asks to try again.
    private func showEmptyForOrder() {
        switch model.supply {
        case .noClips:
            showOnly(emptyView)
        case .failed:
            showOnly(failedView)
        case .filling, .plenty:
            showLooking()
        case .channels, .caughtUp:
            showCaughtUp()
        }
    }

    /// The room is still searching rather than finished: the copy says so and the spinner shows it,
    /// with no action, because the only useful thing here is the sweep already running.
    private func showLooking() {
        lookingView.setMessage(String(
            localized: "Looking further down your follows…", comment: "Clips room, sweeping for this order"))
        lookingView.setFootnote(model.unswept > 0
            ? String(
                localized: "\(model.unswept) channels left to check.",
                comment: "Clips room, how many channels the sweep has not asked yet while it runs")
            : nil)
        showOnly(lookingView, loading: true)
        placeSpinnerBelowCopy(true)
    }

    private func showCaughtUp() {
        caughtUpView.setMessage(model.supply == .channels ? channelsMessage() : caughtUpMessage())
        apply(caughtUpOffer)
        showOnly(caughtUpView)
    }

    /// What caught up means in this order, since having seen everything is a different
    /// achievement in each one.
    private func caughtUpMessage() -> String {
        switch model.mode {
        case .fresh:
            return String(localized: "You're caught up on everything new.", comment: "Clips room, caught up on fresh")
        case .top:
            return String(localized: "You've seen the top clips from the channels you follow.", comment: "Clips room, caught up on top")
        case .catchUp:
            return String(localized: "You've seen the last three months of clips.", comment: "Clips room, caught up on catch up")
        }
    }

    /// The honest middle state: everything asked for has been watched, but the follow list is wider
    /// than the sweep has reached, so the room says which half of that is true.
    private func channelsMessage() -> String {
        String(
            localized: "You've seen every clip from the channels checked so far.",
            comment: "Clips room, caught up on the channels swept, more still to look through")
    }

    /// The next real thing to do, in the order the room can actually do it: the channels the sweep
    /// has not asked, then the tape again, then nothing at all, because a retry here would turn an
    /// achievement back into a failure.
    private var caughtUpOffer: CaughtUpAction {
        if model.unswept > 0 { return .lookThrough(model.unswept) }
        if model.canReplay { return .replay }
        return .nothing
    }

    /// Gives the caught-up view its action, and only touches it when the offer changed: rewriting a
    /// button on every render makes a stable card look like it is churning.
    private func apply(_ action: CaughtUpAction) {
        guard action != caughtUpAction else { return }
        caughtUpAction = action
        switch action {
        case .lookThrough(let count):
            caughtUpView.setAction(
                title: nextCheckTitle(for: count),
                footnote: nextCheckFootnote(for: count)
            ) { [weak self] in self?.runCaughtUpAction() }
        case .replay:
            caughtUpView.setAction(
                title: String(localized: "Watch these again", comment: "Clips room, caught up, replay the tape"),
                footnote: nil
            ) { [weak self] in self?.runCaughtUpAction() }
        case .nothing:
            caughtUpView.hideAction()
        }
    }

    /// What the next check will really do, said once so the caught-up card and the end card cannot
    /// promise different amounts of work: one check asks `channelsPerCheck` channels, never the
    /// whole unchecked list at once.
    private func nextCheckTitle(for count: Int) -> String {
        let next = min(count, max(1, model.channelsPerCheck))
        return next < count
            ? String(
                localized: "Check \(next) more channels",
                comment: "Clips room, ask the next batch of followed channels for clips")
            : String(
                localized: "Check the remaining \(count) channels",
                comment: "Clips room, ask every followed channel still unchecked")
    }

    private func nextCheckFootnote(for count: Int) -> String? {
        guard count > max(1, model.channelsPerCheck) else { return nil }
        return String(
            localized: "\(count) channels not checked yet.",
            comment: "Clips room, how many followed channels have never been asked for clips")
    }

    /// Runs whichever action the caught-up button offered when it was tapped: the title moves on as
    /// the sweep covers more channels, so the handler reads the room rather than a captured plan.
    private func runCaughtUpAction() {
        if model.unswept > 0 {
            model.checkAgain()
        } else if model.canReplay {
            model.replayTape()
        }
    }

    /// A tape replaces the feed when the order changed, when a replay restarted it, and when it ran
    /// dry: an empty tape must put the old feed away rather than leave it playing under a control
    /// that no longer matches it.
    private func adopt(_ tape: [Clip]) {
        guard !tape.isEmpty else {
            teardownFeed()
            show(model.state)
            return
        }
        guard feed == nil || feedMode != model.mode || feedGeneration != model.replayGeneration else { return }
        showFeed(tape)
    }

    private func teardownFeed() {
        feed?.willMove(toParent: nil)
        feed?.view.removeFromSuperview()
        feed?.removeFromParent()
        feed = nil
        feedMode = nil
        feedGeneration = 0
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    private func showFeed(_ tape: [Clip]) {
        guard !tape.isEmpty else {
            show(.ready)
            return
        }
        setRoomBarHidden(true, animated: true)
        feed?.willMove(toParent: nil)
        feed?.view.removeFromSuperview()
        feed?.removeFromParent()
        let feed = makeFeed(tape)
        self.feed = feed
        feedMode = model.mode
        feedGeneration = model.replayGeneration
        if holdsPlaybackForGate {
            feed.holdForGate()
        }
        addChild(feed)
        Self.fill(view, with: feed.view)
        feed.didMove(toParent: self)
        hideEmptyLayer()
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        MidgarLog.info(
            "clips room: \(tape.count) on the tape in \(model.mode.rawValue), \(model.newCount) unseen, \(model.channelCount) channels",
            category: .playback)
    }

    /// Puts the feed under the room at the room's own size, given to it before it goes in. The hinge has the feed lay
    /// itself out the moment it is inserted, and one held by constraints is still a sliver then: it built several
    /// pages for that sliver and all of them again for the screen.
    static func fill(_ room: UIView, with feedView: UIView) {
        feedView.frame = room.bounds
        feedView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        room.insertSubview(feedView, at: 0)
    }

    private func makeFeed(_ tape: [Clip]) -> ClipFeedViewController {
        let chrome = ClipRoomChrome(
            mode: model.mode,
            freshness: freshnessLine(),
            onMode: { [weak self] mode in self?.model.setMode(mode) },
            onExit: { [weak self] in
                (self?.tabBarController as? RootTabBarController)?.leaveClipsRoom()
            },
            trailer: trailer()
        )
        let feed = ClipFeedViewController(
            clips: tape,
            startIndex: 0,
            pager: ClipsPager(model: model),
            images: images,
            room: chrome
        )
        feed.trailerProvider = { [weak self] in self?.trailer() }
        feed.channelLink = { [weak self] clip in self?.model.link(for: clip.broadcasterID) }
        feed.onOpenChannel = { [weak self] link in self?.openChannel(link) }
        feed.onShown = { [weak self] clip, watch in
            Task { [weak self] in
                await self?.model.markShown(clip, watched: watch.seconds, completed: watch.completed)
            }
        }
        feed.onWatched = { [weak self] clip, watch in
            Task { [weak self] in
                await self?.model.markWatched(clip, watched: watch.seconds, completed: watch.completed)
            }
        }
        return feed
    }

    /// Leaves the room for the clip's channel: the gate closes on the channel page, opened in the room
    /// the viewer came from.
    private func openChannel(_ link: ClipChannelLink) {
        (tabBarController as? RootTabBarController)?.leaveClipsRoom(openingChannel: link)
    }

    /// The end of the tape, where the feed stops rather than serving the same forty clips again. It
    /// is built from the supply every time it appears: a followed channel live right now comes first,
    /// because the live stream is what the clips are for; a tape that ended with channels still to
    /// look through says so and offers them, and only a fully covered graph says "caught up". An end
    /// card in Catch up also offers no switch to the order it is already in.
    private func trailer() -> ClipFeedTrailer {
        var actions: [(title: String, handler: () -> Void)] = []
        if let live = model.liveLink(preferring: model.tape.last?.broadcasterID) {
            actions.append((
                title: String(
                    localized: "Watch \(live.name), live now",
                    comment: "Clips room, end of the tape, open a followed channel that is live"),
                handler: { [weak self] in self?.openChannel(live) }
            ))
        }
        if model.unswept > 0 {
            actions.append((
                title: nextCheckTitle(for: model.unswept),
                handler: { [weak self] in self?.model.checkAgain() }
            ))
        } else if model.mode != .catchUp {
            actions.append((
                title: String(localized: "Catch up on what I missed", comment: "Clips room, switch to catch up"),
                handler: { [weak self] in self?.model.setMode(.catchUp) }
            ))
        }
        actions.append((
            title: String(localized: "Back to the top", comment: "Clips room, replay the tape"),
            handler: { [weak self] in self?.feed?.restart() }
        ))
        let title = model.unswept > 0
            ? String(localized: "That's everything so far", comment: "Clips room, end of the tape with channels left")
            : String(localized: "You're caught up", comment: "Clips room, end of the tape")
        let message = model.unswept > 0
            ? String(
                localized: "\(model.unswept) channels are still waiting to be checked.",
                comment: "Clips room, end of the tape, how many channels are left")
            : String(
                localized: "\(model.tape.count) clips from \(model.channelCount) channels you follow.",
                comment: "Clips room, end of the tape summary")
        return ClipFeedTrailer(title: title, message: message, actions: actions)
    }

    /// How much this order has, said in the terms of the order: what is new, what is top, or what
    /// is still waiting to be caught up on.
    private func freshnessLine() -> String? {
        let count = model.newCount
        guard count > 0 else { return nil }
        switch model.mode {
        case .fresh:
            return String(localized: "\(count) new since you last looked", comment: "Clips room, how many clips are new")
        case .top:
            return String(localized: "\(count) top clips from your follows", comment: "Clips room, how many top clips there are")
        case .catchUp:
            return String(localized: "\(count) still to catch up on", comment: "Clips room, how many clips are left to catch up on")
        }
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
