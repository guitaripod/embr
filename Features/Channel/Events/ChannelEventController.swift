import UIKit
import Combine
import EmbrCore
import MidgarCore

/// Runs the channel page's poll and prediction card: reads each look the poller takes into a tally, keeps how the
/// shares moved for the details page, lets `EventCardPolicy` decide whether the card is open, a pill or gone, and
/// animates the card and the strip behind it between those. A tick once a second moves the clock and lets cards fold
/// and results leave on time; it runs only while there is something to show.
@MainActor
final class ChannelEventController {
    /// The card and the strip behind it are built when a channel's first poll or prediction arrives: most visits never
    /// see one, and building it was a quarter of the time a channel page took to open.
    private(set) lazy var card = makeCard()
    private(set) lazy var backdrop = makeBackdrop()
    private(set) var hasCard = false
    let tallies = CurrentValueSubject<EventTally?, Never>(nil)
    private(set) var history = EventHistory()

    /// Called when the card appears, leaves or changes height, so the page can lay out around it.
    var onLayoutChange: (() -> Void)?
    /// Called once the card is built, for the page to put it over the chat.
    var onCardBuilt: (() -> Void)?
    /// Presents the details page.
    var presentDetails: ((UIViewController) -> Void)?

    private let channelLogin: String
    private let store: SettingsStore
    private var policy: EventCardPolicy
    private var events = ChannelEvents.empty
    private var ticker: Timer?
    private var isActive = false
    private var fitsOpen = true
    private var fitsPill = true
    private var shown: EventCardPolicy.Presentation = .hidden
    private var isWriting = false
    private var isAhead = false
    private var suppressed: Bool { isWriting || isAhead }
    private var cancellables = Set<AnyCancellable>()

    /// Chat columns shorter than these keep the card folded, or go without it: the conversation outranks the poll.
    static let minimumChatForOpen: CGFloat = 400
    static let minimumChatForPill: CGFloat = 190

    init(channelLogin: String, store: SettingsStore = .shared) {
        self.channelLogin = channelLogin
        self.store = store
        policy = EventCardPolicy(arrival: store.current.eventCardArrival)
        observeSettings()
    }

    private func makeCard() -> ChannelEventCardView {
        let card = ChannelEventCardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.isHidden = true
        card.isUserInteractionEnabled = !suppressed
        card.onOpen = { [weak self] in self?.send(.open) }
        card.onFold = { [weak self] in self?.send(.fold) }
        card.onDismiss = { [weak self] in self?.dismiss() }
        card.onDetails = { [weak self] in self?.showDetails() }
        card.menuProvider = { [weak self] in self?.menu() }
        return card
    }

    private func makeBackdrop() -> EventBackdropView {
        let backdrop = EventBackdropView()
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.isHidden = true
        return backdrop
    }

    private func buildCardIfNeeded() {
        guard !hasCard else { return }
        hasCard = true
        onCardBuilt?()
    }

    /// Follows a poller's looks at the channel.
    func bind(_ source: some Publisher<ChannelEvents, Never>) {
        source
            .receive(on: DispatchQueue.main)
            .sink { [weak self] events in
                MainActor.assumeIsolated { self?.receive(events) }
            }
            .store(in: &cancellables)
    }

    /// Keeps the card out of the way while the viewer writes a message; call inside the page's animation.
    func setSuppressed(_ suppressed: Bool) {
        isWriting = suppressed
        applySuppression()
    }

    /// Keeps the card away, and quiet, while the chat shows an earlier moment of the stream: a poll or its result would
    /// give away what is still to come. Call inside the page's animation.
    func setAhead(_ ahead: Bool) {
        guard ahead != isAhead else { return }
        isAhead = ahead
        applySuppression()
    }

    private func applySuppression() {
        guard hasCard else { return }
        card.isUserInteractionEnabled = !suppressed
        guard shown != .hidden else { return }
        card.alpha = suppressed ? 0 : 1
        backdrop.alpha = suppressed ? 0 : 1
    }

    /// Whether the card takes room over the chat right now.
    var isShowing: Bool { shown != .hidden }

    func resume() {
        isActive = true
        updateTicker()
        refresh(animated: false)
    }

    func pause() {
        isActive = false
        stopTicker()
        if hasCard { card.pause() }
    }

    /// The height of the chat column the card sits over, and how much of it lies over the home indicator, read on every
    /// layout pass.
    func hostHeightChanged(_ height: CGFloat, foot: CGFloat) {
        let open = height - foot >= Self.minimumChatForOpen
        let pill = height >= Self.minimumChatForPill
        guard open != fitsOpen || pill != fitsPill else { return }
        fitsOpen = open
        fitsPill = pill
        apply(animated: false)
    }

    private func receive(_ events: ChannelEvents) {
        self.events = events
        refresh(animated: true)
    }

    /// Reads the latest look into a tally at this moment and hands it to the policy and the card.
    private func refresh(animated: Bool) {
        let now = Date().timeIntervalSince1970
        let tally = EventTally.make(events, now: now)
        let previous = tallies.value
        let changes = tally?.changes(since: previous)
        if let tally { history.record(tally, at: now) } else { history.reset() }
        let wasShown = shown
        policy.send(.tally(tally), now: now)
        tallies.send(tally)
        if let tally {
            buildCardIfNeeded()
            card.show(tally, gains: changes?.gains ?? [], now: now)
            feel(tally, previous: previous, changes: changes, wasShown: wasShown)
        }
        apply(animated: animated)
        updateTicker()
    }

    /// A light tap when an event arrives, a tick when the lead changes hands while the card is open, and a success
    /// when the result comes in.
    private func feel(_ tally: EventTally, previous: EventTally?, changes: EventTally.Changes?, wasShown: EventCardPolicy.Presentation) {
        guard isActive, !isAhead, policy.presentation != .hidden else { return }
        if previous?.id != tally.id {
            Haptics.impact(.light)
            MidgarLog.info("\(tally.kind == .poll ? "poll" : "prediction") on \(channelLogin): \(tally.rows.count) choices, \(tally.phase)", category: .chat)
        } else if changes?.phaseChanged == true, tally.phase == .ended {
            Haptics.notify(.success)
            MidgarLog.info("\(tally.kind == .poll ? "poll" : "prediction") result on \(channelLogin): \(tally.winners.map(\.title))", category: .chat)
        } else if changes?.leadChanged == true, wasShown == .open {
            Haptics.selection()
        }
    }

    private func send(_ input: EventCardPolicy.Input) {
        policy.send(input, now: Date().timeIntervalSince1970)
        apply(animated: true)
        updateTicker()
    }

    private func dismiss() {
        send(.dismiss)
        if hasCard { card.resetPosition() }
    }

    /// The presentation the room allows: an open card folds in a short chat column, and goes away in a very short one.
    private var allowed: EventCardPolicy.Presentation {
        switch policy.presentation {
        case .open where fitsOpen: .open
        case .open, .pill: fitsPill ? .pill : .hidden
        case .hidden: .hidden
        }
    }

    private func apply(animated: Bool) {
        let target = allowed
        guard target != shown else { return }
        let from = shown
        shown = target
        let animate = animated && !Motion.reduced && card.window != nil
        if target == .hidden {
            hide(animated: animate)
        } else if from == .hidden {
            reveal(target, animated: animate)
        } else {
            morph(to: target, animated: animate)
        }
    }

    private func reveal(_ presentation: EventCardPolicy.Presentation, animated: Bool) {
        card.setPresentation(presentation)
        card.layer.removeAllAnimations()
        card.isHidden = false
        backdrop.isHidden = false
        bringForward()
        onLayoutChange?()
        card.superview?.layoutIfNeeded()
        let visible: CGFloat = suppressed ? 0 : 1
        guard animated else {
            card.alpha = visible
            card.transform = .identity
            backdrop.alpha = visible
            return
        }
        card.alpha = 0
        backdrop.alpha = 0
        card.transform = CGAffineTransform(translationX: 0, y: -24).scaledBy(x: 0.96, y: 0.96)
        UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.card.alpha = visible
            self.card.transform = .identity
            self.backdrop.alpha = visible
        }
    }

    private func morph(to presentation: EventCardPolicy.Presentation, animated: Bool) {
        guard animated, let host = card.superview else {
            card.setPresentation(presentation)
            onLayoutChange?()
            return
        }
        host.layoutIfNeeded()
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.card.setPresentation(presentation)
            host.layoutIfNeeded()
        }
        onLayoutChange?()
    }

    private func hide(animated: Bool) {
        let finish = { [weak self] in
            guard let self, self.shown == .hidden else { return }
            self.card.isHidden = true
            self.backdrop.isHidden = true
            self.card.resetPosition()
            self.card.setPresentation(.hidden)
            self.onLayoutChange?()
        }
        guard animated, card.alpha > 0 else {
            finish()
            return
        }
        UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
            self.card.alpha = 0
            self.card.transform = CGAffineTransform(translationX: 0, y: -16).scaledBy(x: 0.97, y: 0.97)
            self.backdrop.alpha = 0
        } completion: { _ in finish() }
    }

    /// Puts the strip and the card on top of the chat, which is attached after the page is built.
    func bringForward() {
        guard hasCard, let host = card.superview, !card.isHidden else { return }
        host.bringSubviewToFront(backdrop)
        host.bringSubviewToFront(card)
    }

    private func updateTicker() {
        let needed = isActive && (policy.presentation != .hidden || policy.foldsAt != nil || policy.leavesAt != nil)
        if needed { startTicker() } else { stopTicker() }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    /// Moves the clock, lets the clock's end turn an open event into a closing one, and lets the policy fold or retire
    /// the card on time.
    private func tick() {
        let now = Date().timeIntervalSince1970
        if let tally = EventTally.make(events, now: now) {
            if tally.phase != tallies.value?.phase {
                card.show(tally, gains: [], now: now)
                tallies.send(tally)
            } else {
                card.tick(now: now)
            }
        }
        policy.send(.tick, now: now)
        apply(animated: true)
        updateTicker()
    }

    private func observeSettings() {
        store.changes
            .map(\.eventCardArrival)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] arrival in
                MainActor.assumeIsolated {
                    guard let self, self.policy.arrival != arrival else { return }
                    self.send(.arrival(arrival))
                }
            }
            .store(in: &cancellables)
    }

    private func menu() -> UIMenu? {
        guard let tally = tallies.value else { return nil }
        let toggle = shown == .open
            ? UIAction(title: String(localized: "Fold"), image: UIImage(systemName: "rectangle.compress.vertical")) { [weak self] _ in self?.send(.fold) }
            : UIAction(title: String(localized: "Open"), image: UIImage(systemName: "rectangle.expand.vertical")) { [weak self] _ in self?.send(.open) }
        let details = UIAction(title: String(localized: "Details"), image: UIImage(systemName: "chart.xyaxis.line")) { [weak self] _ in self?.showDetails() }
        let hide = UIAction(
            title: tally.kind == .poll ? String(localized: "Hide This Poll") : String(localized: "Hide This Prediction"),
            image: UIImage(systemName: "eye.slash")
        ) { [weak self] _ in self?.dismiss() }
        let arrivals = UIMenu(title: String(localized: "New Polls and Predictions"), options: .displayInline, children: EventCardPolicy.Arrival.allCases.map { arrival in
            UIAction(title: arrival.title, image: UIImage(systemName: arrival.symbol), state: arrival == policy.arrival ? .on : .off) { [weak self] _ in
                self?.store.update { $0.eventCards = arrival == .open ? nil : arrival.rawValue }
            }
        })
        return UIMenu(children: [UIMenu(options: .displayInline, children: [details, toggle, hide]), arrivals])
    }

    func showDetails() {
        guard tallies.value != nil else { return }
        Haptics.selection()
        let details = ChannelEventDetailViewController(controller: self, channelLogin: channelLogin)
        presentDetails?(details)
    }

    #if DEBUG
    /// Opens, folds, hides or shows the details for a capture, `delay` seconds from now.
    func pose(_ action: String, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            switch action {
            case "open": self.send(.open)
            case "pill", "fold": self.send(.fold)
            case "hide": self.dismiss()
            case "detail", "details": self.showDetails()
            default: break
            }
        }
    }
    #endif

    isolated deinit { ticker?.invalidate() }
}

extension EventCardPolicy.Arrival {
    var title: String {
        switch self {
        case .open: String(localized: "Open, Then Fold")
        case .pill: String(localized: "Folded")
        case .off: String(localized: "Off")
        }
    }

    var symbol: String {
        switch self {
        case .open: "rectangle.expand.vertical"
        case .pill: "capsule"
        case .off: "eye.slash"
        }
    }
}

/// The strip behind the card: the page's own background down to the card's bottom, fading out just below it so a line
/// of chat slides under softly instead of being cut.
@MainActor
final class EventBackdropView: UIView {
    static let fade: CGFloat = 16

    override class var layerClass: AnyClass { CAGradientLayer.self }

    private var gradient: CAGradientLayer { layer as! CAGradientLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let solid = bounds.height > 0 ? max(0, (bounds.height - Self.fade) / bounds.height) : 1
        gradient.locations = [0, NSNumber(value: Double(solid)), 1]
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyColors()
    }

    private func applyColors() {
        let color = Theme.background.resolvedColor(with: traitCollection)
        gradient.colors = [color.cgColor, color.cgColor, color.withAlphaComponent(0).cgColor]
    }
}
