import UIKit
import Combine
import EmbrCore
import MidgarCommerce
import MidgarCore

/// Embr Studio on iPhone and iPad: the streamer's own chat with its message box and moderation, the channel's numbers,
/// the ad clock and the alert feed. On an iPad or a wide window the alerts sit beside chat; on an iPhone they share the
/// space with chat behind a switch. Moments show over chat as they do on the TV.
final class StudioViewController: UIViewController {
    private let session: StudioSession
    private let activity: ActivityStore
    private let activityAPI: StudioAPI
    private lazy var activityItem = UIBarButtonItem(
        image: UIImage(systemName: "list.bullet.rectangle.portrait"),
        primaryAction: UIAction(title: String(localized: "Activity", comment: "Studio activity page title")) { [weak self] _ in self?.openActivity() }
    )
    private let settings: StudioSettingsStore
    private let pro: StudioProStore
    private let chatController: ChatViewController
    private var scale: StudioScale
    private let onAir: StudioOnAirStripView
    private let adClock: StudioAdClockView
    private let feed: StudioAlertFeedView
    private let feedScroll = UIScrollView()
    private let topMoment: StudioTopMomentView
    private let liveMoment: StudioLiveMomentView
    private let switcher = UISegmentedControl(items: [String(localized: "Chat", comment: "Studio iPhone switch"), String(localized: "Alerts", comment: "Studio iPhone switch")])
    private let chatArea = UIView()
    private let rail = UIStackView()
    private let alerts = UIStackView()
    private let offlineLabel = UILabel()
    private let offlineScroll = UIScrollView()
    private let sampleBadge = UILabel()
    private var cancellables = Set<AnyCancellable>()
    private var wide = false
    private var isLow = false
    private var makesRoom = false
    private var writingRoom: WritingRoom?
    private var chatUnderRest: NSLayoutConstraint?
    private lazy var chatAtBar = chatArea.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)
    private var layoutConstraints: [NSLayoutConstraint] = []
    private var shownLive: Bool?

    init(session: StudioSession, isAnonymous: Bool, userLogin: String?, api: StudioAPI = StudioAPIClient.shared, settings: StudioSettingsStore = .shared, pro: StudioProStore = .shared) {
        self.session = session
        activity = session.snapshot.isSample ? .sample() : ActivityStore(channelID: session.snapshot.channel.id)
        activityAPI = session.snapshot.isSample ? SampleStudioAPI() : api
        self.settings = settings
        self.pro = pro
        scale = Self.scaleToStartWith()
        onAir = StudioOnAirStripView(scale: scale)
        adClock = StudioAdClockView(scale: scale)
        feed = StudioAlertFeedView(scale: scale, limit: 40)
        topMoment = StudioTopMomentView(scale: scale)
        liveMoment = StudioLiveMomentView(scale: scale)
        chatController = ChatViewController(
            viewModel: session.chat,
            isAnonymous: isAnonymous,
            currentUserLogin: userLogin,
            broadcasterLogin: session.snapshot.channel.broadcasterLogin,
            readOnly: session.snapshot.isSample && isAnonymous
        )
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    /// The window the studio opens into decides its type scale: a wide one gets the couch-sized
    /// one, a phone-shaped one the tighter, also when it lies on its side, where the larger letters
    /// left the goal under the channel's name half a line. Read from the scene, since the page is
    /// built before it is in a window.
    private static func scaleToStartWith() -> StudioScale {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        return scale(for: scene?.coordinateSpace.bounds.size ?? .zero)
    }

    static func scale(for window: CGSize) -> StudioScale {
        window.width >= 760 && !OrientationCoordinator.isSideways(window) ? .pad : .phone
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if !session.snapshot.isSample {
            let channel = session.snapshot.channel
            chatController.pageToShare = { _ in .channel(id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName) }
        }
        view.backgroundColor = StudioPalette.background
        navigationItem.title = String(localized: "Embr Studio", comment: "Studio screen title")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.close() })
        navigationItem.rightBarButtonItems = [UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: makeMenu()), activityItem]
        keepTitleWhole()
        build()
        bind()
        Task { [weak self] in await self?.activity.load() }
        showToThank()
        relayout(for: view.bounds.size)
        render(session.snapshot)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("studio", feature: true)
        session.start()
        updateAwake()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setNavigationBarHidden(false, animated: animated)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { _ in self.relayout(for: size) }
    }

    private func close() {
        session.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        dismiss(animated: true)
    }

    private func build() {
        addChild(chatController)
        chatController.view.translatesAutoresizingMaskIntoConstraints = false
        chatArea.addSubview(chatController.view)
        chatController.didMove(toParent: self)
        chatArea.layer.cornerRadius = scale.corner
        chatArea.layer.cornerCurve = .continuous
        chatArea.clipsToBounds = true
        chatArea.layer.borderWidth = 1
        chatArea.layer.borderColor = StudioPalette.line.cgColor
        [topMoment, liveMoment].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            chatArea.addSubview($0)
        }
        alerts.axis = .vertical
        alerts.spacing = 12
        alerts.addArrangedSubview(feed)
        alerts.translatesAutoresizingMaskIntoConstraints = false
        feedScroll.addSubview(alerts)
        feedScroll.alwaysBounceVertical = true
        rail.axis = .vertical
        rail.spacing = scale.spacing
        rail.addArrangedSubview(adClock)
        switcher.selectedSegmentIndex = 0
        switcher.addAction(UIAction { [weak self] _ in self?.showSegment() }, for: .valueChanged)
        offlineLabel.font = scale.font(scale.body, .semibold, style: .body)
        offlineLabel.textColor = StudioPalette.muted
        offlineLabel.numberOfLines = 0
        offlineLabel.textAlignment = .center
        offlineLabel.translatesAutoresizingMaskIntoConstraints = false
        offlineScroll.addSubview(offlineLabel)
        offlineScroll.isHidden = true
        sampleBadge.text = "  " + String(localized: "SAMPLE STREAM", comment: "Studio sample stream badge") + "  "
        sampleBadge.font = scale.font(scale.caption, .heavy, style: .caption1)
        sampleBadge.backgroundColor = StudioPalette.emberLight
        sampleBadge.textColor = UIColor(white: 0.05, alpha: 1)
        sampleBadge.layer.cornerRadius = 6
        sampleBadge.clipsToBounds = true
        sampleBadge.isHidden = true
        [onAir, sampleBadge, rail, switcher, chatArea, feedScroll, offlineScroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        let offlineHeight = offlineScroll.contentLayoutGuide.heightAnchor.constraint(equalTo: offlineScroll.safeAreaLayoutGuide.heightAnchor)
        offlineHeight.priority = .defaultLow
        writingRoom = WritingRoom(on: view) { [weak self] in self?.makeRoomToWrite() }
        NSLayoutConstraint.activate([
            chatController.view.topAnchor.constraint(equalTo: chatArea.topAnchor),
            chatController.view.leadingAnchor.constraint(equalTo: chatArea.leadingAnchor),
            chatController.view.trailingAnchor.constraint(equalTo: chatArea.trailingAnchor),
            chatController.view.bottomAnchor.constraint(equalTo: chatArea.bottomAnchor),
            alerts.topAnchor.constraint(equalTo: feedScroll.contentLayoutGuide.topAnchor),
            alerts.leadingAnchor.constraint(equalTo: feedScroll.frameLayoutGuide.leadingAnchor),
            alerts.trailingAnchor.constraint(equalTo: feedScroll.frameLayoutGuide.trailingAnchor),
            alerts.bottomAnchor.constraint(equalTo: feedScroll.contentLayoutGuide.bottomAnchor),
            feedScroll.upAndDownOnly(),
            sampleBadge.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            sampleBadge.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            offlineScroll.topAnchor.constraint(equalTo: chatArea.topAnchor),
            offlineScroll.leadingAnchor.constraint(equalTo: chatArea.leadingAnchor),
            offlineScroll.trailingAnchor.constraint(equalTo: chatArea.trailingAnchor),
            offlineScroll.bottomAnchor.constraint(equalTo: chatArea.bottomAnchor),
            offlineScroll.upAndDownOnly(),
            offlineHeight,
            offlineLabel.centerYAnchor.constraint(equalTo: offlineScroll.contentLayoutGuide.centerYAnchor),
            offlineLabel.topAnchor.constraint(greaterThanOrEqualTo: offlineScroll.contentLayoutGuide.topAnchor, constant: 12),
            offlineLabel.centerXAnchor.constraint(equalTo: offlineScroll.frameLayoutGuide.centerXAnchor),
            offlineLabel.widthAnchor.constraint(equalTo: offlineScroll.frameLayoutGuide.widthAnchor, constant: -48).aheadOfWords(),
        ])
        adClock.onSnooze = { [weak self] in self?.snooze() }
        adClock.onRunAd = { [weak self] in self?.runAd() }
        topMoment.onAction = { [weak self] moment in
            if case .spamWave = moment { self?.setShield(true) }
        }
        topMoment.onDismiss = { [weak self] moment in
            switch moment {
            case .spamWave: self?.session.dismissSpamWarning()
            case .banner: self?.session.dismissBanner()
            case .away: self?.session.dismissAway()
            default: break
            }
        }
    }

    /// Side by side when there is room for a rail beside a usable chat, stacked otherwise. A phone lying on its side has no
    /// height for the ad clock and a switch over the chat, so it is side by side too, and there everything but the chat stands
    /// in one column that scrolls: nothing is squeezed, and no card covers the few lines of chat.
    func relayout(for size: CGSize) {
        isLow = OrientationCoordinator.isSideways(size)
        wide = isLow || size.width >= 760
        onAir.isNarrow = !isLow
        topMoment.isNarrow = !isLow && (wide ? size.width - 416 : size.width) < 600
        NSLayoutConstraint.deactivate(layoutConstraints)
        let guide = view.safeAreaLayoutGuide
        let margin: CGFloat = wide && !isLow ? 20 : 12
        placeCards(margin: margin)
        var constraints = [
            onAir.topAnchor.constraint(equalTo: guide.topAnchor, constant: wide && !isLow ? 12 : 8),
            onAir.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin),
            onAir.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
            chatArea.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin),
        ]
        if wide {
            let usual = feedScroll.widthAnchor.constraint(equalToConstant: 360)
            usual.priority = .required - 1
            constraints += [
                usual,
                chatArea.widthAnchor.constraint(greaterThanOrEqualTo: feedScroll.widthAnchor, multiplier: 1.1),
                feedScroll.leadingAnchor.constraint(equalTo: chatArea.trailingAnchor, constant: 16),
                feedScroll.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
                switcher.topAnchor.constraint(equalTo: onAir.bottomAnchor),
                switcher.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            ]
            constraints += isLow ? [
                chatArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                feedScroll.topAnchor.constraint(equalTo: chatArea.topAnchor),
                feedScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ] : [
                chatArea.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -margin),
                rail.topAnchor.constraint(equalTo: chatArea.topAnchor),
                rail.leadingAnchor.constraint(equalTo: feedScroll.leadingAnchor),
                rail.trailingAnchor.constraint(equalTo: feedScroll.trailingAnchor),
                feedScroll.topAnchor.constraint(equalTo: rail.bottomAnchor, constant: 12),
                feedScroll.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -margin),
            ]
        } else {
            constraints += [
                rail.topAnchor.constraint(equalTo: onAir.bottomAnchor, constant: 10),
                rail.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin),
                rail.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
                switcher.topAnchor.constraint(equalTo: rail.bottomAnchor, constant: 10),
                switcher.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin),
                switcher.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
                chatArea.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
                chatArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                feedScroll.topAnchor.constraint(equalTo: chatArea.topAnchor),
                feedScroll.leadingAnchor.constraint(equalTo: chatArea.leadingAnchor),
                feedScroll.trailingAnchor.constraint(equalTo: chatArea.trailingAnchor),
                feedScroll.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            ]
        }
        layoutConstraints = constraints + cardConstraints(margin: margin)
        chatUnderRest?.isActive = false
        chatAtBar.isActive = false
        chatUnderRest = wide
            ? chatArea.topAnchor.constraint(equalTo: onAir.bottomAnchor, constant: isLow ? 10 : 16)
            : chatArea.topAnchor.constraint(equalTo: switcher.bottomAnchor, constant: 10)
        NSLayoutConstraint.activate(layoutConstraints)
        (makesRoom ? chatAtBar : chatUnderRest)?.isActive = true
        switcher.isHidden = wide
        rail.isHidden = adClock.isHidden && (isLow || !wide)
        showSegment()
    }

    /// The band and the card of a moment stand over the chat, the ad clock beside or above it. On a low page the band runs
    /// across both columns, and the card and the clock lead the alerts.
    private func placeCards(margin: CGFloat) {
        if isLow {
            view.addSubview(topMoment)
            alerts.adopt(liveMoment, at: 0)
            alerts.adopt(rail, at: 1)
        } else {
            if topMoment.superview !== chatArea { chatArea.addSubview(topMoment) }
            if liveMoment.superview !== chatArea { chatArea.addSubview(liveMoment) }
            if rail.superview !== view { view.insertSubview(rail, belowSubview: chatArea) }
        }
    }

    private func cardConstraints(margin: CGFloat) -> [NSLayoutConstraint] {
        let gap = scale.spacing
        let band = [
            topMoment.topAnchor.constraint(equalTo: chatArea.topAnchor, constant: gap),
            topMoment.leadingAnchor.constraint(equalTo: chatArea.leadingAnchor, constant: gap),
            topMoment.trailingAnchor.constraint(equalTo: isLow ? feedScroll.trailingAnchor : chatArea.trailingAnchor, constant: -gap),
        ]
        guard !isLow else { return band }
        let restingPlace = liveMoment.bottomAnchor.constraint(equalTo: chatArea.bottomAnchor, constant: -84)
        restingPlace.priority = .defaultHigh - 1
        let foot = liveMoment.bottomAnchor.constraint(lessThanOrEqualTo: chatArea.bottomAnchor, constant: -gap)
        foot.priority = .required - 1
        return band + [
            liveMoment.leadingAnchor.constraint(equalTo: chatArea.leadingAnchor, constant: gap),
            liveMoment.trailingAnchor.constraint(equalTo: chatArea.trailingAnchor, constant: -gap),
            liveMoment.topAnchor.constraint(greaterThanOrEqualTo: chatArea.topAnchor, constant: gap),
            restingPlace,
            foot,
        ]
    }

    /// Where the keyboard leaves no room for the message field and a few lines of chat, what stands over the chat steps aside
    /// while the streamer writes, and stays away until they are done. On a phone lying on its side the page's bar goes too.
    private func makeRoomToWrite() {
        let clock = rail.isHidden ? 0 : rail.bounds.height + 10
        let above = onAir.bounds.height + 18 + (wide ? 0 : clock + switcher.bounds.height + 10)
        let makes = chatController.isComposing && (writingRoom?.height).map { makesRoom || $0 < above + WritingRoom.needed } ?? false
        guard makes != makesRoom else { return }
        makesRoom = makes
        chatUnderRest?.isActive = false
        chatAtBar.isActive = false
        (makes ? chatAtBar : chatUnderRest)?.isActive = true
        ([onAir] + (wide ? [] : [rail, switcher])).forEach { $0.alpha = makes ? 0 : 1 }
        navigationController?.setNavigationBarHidden(makes && isLow, animated: true)
        view.layoutIfNeeded()
    }

    private func showSegment() {
        let alerts = !wide && switcher.selectedSegmentIndex == 1
        chatArea.isHidden = alerts
        feedScroll.isHidden = !wide && !alerts
        offlineScroll.isHidden = alerts || session.snapshot.isLive || session.snapshot.isSample
    }

    private func bind() {
        session.activity
            .sink { [weak self] signal in self?.activity.apply(signal) }
            .store(in: &cancellables)
        activity.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.showToThank() }
            .store(in: &cancellables)
        session.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snapshot in self?.render(snapshot) }
            .store(in: &cancellables)
        session.sounds
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sound in self?.play(sound) }
            .store(in: &cancellables)
        settings.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let self else { return }
                self.session.updatePreferences(value.effectiveAlerts)
                self.render(self.session.snapshot)
            }
            .store(in: &cancellables)
        pro.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.render(self.session.snapshot)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.session.suspend() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.session.resume() }
            .store(in: &cancellables)
    }

    private var hasPro: Bool { pro.hasPro || session.snapshot.isSample }

    private func render(_ snapshot: StudioSession.Snapshot) {
        onAir.show(snapshot, showsViewers: settings.current.showsViewers)
        adClock.show(snapshot, hasPro: hasPro)
        topMoment.show(StudioTopMoment.current(snapshot), now: snapshot.now, canModerate: snapshot.can(.moderation))
        liveMoment.show(snapshot)
        feed.show(snapshot.feed, now: snapshot.now)
        sampleBadge.isHidden = true
        navigationItem.title = snapshot.isSample
            ? String(localized: "Sample Stream", comment: "Studio screen title on the sample stream")
            : String(localized: "Embr Studio", comment: "Studio screen title")
        fitTitle()
        let live = snapshot.isLive || snapshot.isSample
        rail.isHidden = adClock.isHidden && (isLow || !wide)
        offlineScroll.isHidden = live || chatArea.isHidden
        if !live {
            var lines = [String(localized: "You're offline. Studio comes alive the moment you go live.", comment: "Studio iOS offline")]
            if let segment = snapshot.nextStream {
                lines.append(String(localized: "Next stream: \(StudioFormat.schedule(segment, now: snapshot.now))", comment: "Studio iOS offline"))
            }
            if let recap = snapshot.recap {
                lines.append(String(localized: "Last stream: \(recap.peakViewers) peak viewers, +\(recap.followers) followers, \(recap.subscriptions + recap.giftedSubscriptions) subs and gifts.", comment: "Studio iOS offline recap"))
            }
            offlineLabel.text = lines.joined(separator: "\n\n")
        }
        chatController.view.isHidden = !live
        if shownLive != live {
            shownLive = live
            updateAwake()
            if live { pro.noteLiveStream(role: snapshot.role, isSample: snapshot.isSample) }
        }
    }

    private func updateAwake() {
        let live = session.snapshot.isLive || session.snapshot.isSample
        UIApplication.shared.isIdleTimerDisabled = live && settings.current.stayAwakeWhileLive
    }

    private func play(_ sound: StudioSound) {
        guard hasPro, settings.current.micHearsTV != true else { return }
        StudioChimes.shared.play(sound, volume: settings.current.soundVolume)
    }

    /// The menu is built each time it opens, so the once-a-second render never replaces a menu someone has open.
    private func makeMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.menuItems() ?? [])
        }])
    }

    private func menuItems() -> [UIMenuElement] {
        let snapshot = session.snapshot
        var items: [UIMenuElement] = []
        let quick = settings.quickMessages.enumerated().map { index, text in
            quickMessageAction(text, locked: !hasPro && index > 0)
        }
        items.append(UIMenu(title: String(localized: "Quick Message", comment: "Studio menu"), image: UIImage(systemName: "text.bubble"), children: quick))
        if snapshot.can(.moderation) {
            items.append(UIAction(title: String(localized: "Chat Modes", comment: "Studio menu"), image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in self?.showChatModes() })
            items.append(UIAction(
                title: snapshot.shieldMode ? String(localized: "Turn Off Shield Mode", comment: "Studio menu") : String(localized: "Turn On Shield Mode", comment: "Studio menu"),
                image: UIImage(systemName: snapshot.shieldMode ? "shield.slash" : "shield"),
                attributes: snapshot.shieldMode ? [] : .destructive
            ) { [weak self] _ in self?.setShield(!snapshot.shieldMode) })
        }
        if !snapshot.isSample { items.append(shareAction(for: snapshot.channel)) }
        items.append(UIAction(title: String(localized: "Studio Settings", comment: "Studio menu"), image: UIImage(systemName: "gearshape")) { [weak self] _ in
            self?.navigationController?.pushViewController(StudioSettingsViewController(), animated: true)
        })
        return items
    }

    /// The streamer's own page for everyone they want in the stream: live picture, chat running, no app needed.
    private func shareAction(for channel: ChannelInfo) -> UIAction {
        UIAction(title: String(localized: "Share My Stream", comment: "Studio menu: sends the page of the streamer's own channel"), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            guard let self else { return }
            ShareSheet.present(
                .channel(id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName), from: self,
                anchor: self.navigationItem.rightBarButtonItem)
        }
    }

    /// A quick message beyond the first shows a lock without Studio Pro and opens the paywall instead of sending.
    private func quickMessageAction(_ text: String, locked: Bool) -> UIAction {
        if locked {
            return UIAction(title: text.holdingNumbers, subtitle: String(localized: "Studio Pro", comment: "Studio quick message locked"), image: UIImage(systemName: "lock.fill")) { [weak self] _ in self?.showPro() }
        }
        return UIAction(title: text.holdingNumbers) { [weak self] _ in
            self?.perform({ [weak self] in _ = try await self?.session.chat.send(text) }, success: String(localized: "Sent to chat", comment: "Studio toast"))
        }
    }

    private func showToast(_ text: String) {
        let toast = UILabel()
        toast.text = "  \(text)  "
        toast.font = .preferredFont(forTextStyle: .subheadline)
        toast.textColor = UIColor(white: 0.05, alpha: 1)
        toast.backgroundColor = StudioPalette.text
        toast.layer.cornerRadius = 16
        toast.clipsToBounds = true
        toast.textAlignment = .center
        toast.numberOfLines = 2
        toast.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -90),
            toast.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
            toast.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
        ])
        UIAccessibility.post(notification: .announcement, argument: text)
        toast.alpha = 0
        UIView.animate(withDuration: 0.2) { toast.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: 3, options: [], animations: { toast.alpha = 0 }, completion: { _ in toast.removeFromSuperview() })
    }

    private func perform(_ work: @escaping @MainActor () async throws -> Void, success: String?) {
        Task { [weak self] in
            do {
                try await work()
                if let success { self?.showToast(success) }
                Haptics.notify(.success)
            } catch StudioSession.ActionError.needsPro {
                self?.showPro()
            } catch StudioSession.ActionError.noSnoozesLeft {
                let refresh = self?.session.snapshot.adClock.nextSnoozeAt
                self?.showToast(refresh.map { String(localized: "No snoozes left. One comes back at \(StudioFormat.clock($0)).", comment: "Studio toast") }
                    ?? String(localized: "No snoozes left right now.", comment: "Studio toast"))
            } catch StudioSession.ActionError.refused(let message) {
                self?.showToast(message)
            } catch {
                self?.showToast(String(localized: "That didn't work. Try again in a moment.", comment: "Studio toast"))
            }
        }
    }

    private func snooze() {
        guard hasPro else { return showPro() }
        perform({ [weak self] in try await self?.session.snooze() }, success: nil)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, let next = self.session.snapshot.adClock.schedule?.nextAdAt else { return }
            self.showToast(String(localized: "Next ad moved to \(StudioFormat.clock(next))", comment: "Studio toast after a snooze"))
        }
    }

    private func runAd() {
        guard hasPro else { return showPro() }
        let sheet = UIAlertController(
            title: String(localized: "Run an Ad Break", comment: "Studio run ad sheet"),
            message: String(localized: "Viewers see ads for the length you pick. Breaks over 90 seconds lose more viewers.", comment: "Studio run ad sheet"),
            preferredStyle: .actionSheet
        )
        for length in AdBreakClock.lengths {
            let title = length == settings.current.defaultAdLength
                ? String(localized: "\(length) seconds (usual)", comment: "Studio run ad length")
                : String(localized: "\(length) seconds", comment: "Studio run ad length")
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.perform({ [weak self] in try await self?.session.runAd(length: length) },
                              success: String(localized: "Ad break started", comment: "Studio toast"))
            })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = adClock
        present(sheet, animated: true)
    }

    private func showChatModes() {
        let sheet = UIAlertController(title: String(localized: "Chat Modes", comment: "Studio chat modes sheet"), message: nil, preferredStyle: .actionSheet)
        let entries: [(String, ChatModeChange)] = [
            (String(localized: "Emote-Only On"), .emoteOnly(true)), (String(localized: "Emote-Only Off"), .emoteOnly(false)),
            (String(localized: "Followers-Only, 10 Minutes"), .followersOnly(minutes: 10)), (String(localized: "Followers-Only Off"), .followersOnly(minutes: nil)),
            (String(localized: "Slow Mode, 10 Seconds"), .slow(seconds: 10)), (String(localized: "Slow Mode Off"), .slow(seconds: nil)),
            (String(localized: "Subscribers-Only On"), .subscribersOnly(true)), (String(localized: "Subscribers-Only Off"), .subscribersOnly(false)),
        ]
        for (title, change) in entries {
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.perform({ [weak self] in try await self?.session.changeChatMode(change) }, success: String(localized: "Chat mode changed", comment: "Studio toast"))
            })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true)
    }

    private func setShield(_ active: Bool) {
        perform({ [weak self] in try await self?.session.setShieldMode(active) },
                success: active ? String(localized: "Shield Mode is on", comment: "Studio toast") : String(localized: "Shield Mode is off", comment: "Studio toast"))
    }

    /// Opens the activity page: every follow, sub, gift, cheer and raid by stream, and who is still to thank.
    private func openActivity() {
        guard !(navigationController?.topViewController is ActivityViewController) else { return }
        navigationController?.pushViewController(ActivityViewController(store: activity, session: session, api: activityAPI), animated: true)
    }

    /// Puts how many moments are still to thank on the activity button, where the system can draw a badge.
    private func showToThank() {
        let count = activity.toThank
        activityItem.accessibilityValue = count > 0 ? String(localized: "\(count) to thank", comment: "Studio activity button, accessibility value") : nil
        if #available(iOS 26.0, *) {
            activityItem.badge = NoticePalette.barBadge(count)
        }
    }

    private func showPro() {
        MidgarPaywallMoments.noteShown(placement: .feature)
        present(StudioProViewController.sheet(), animated: true)
    }

    #if DEBUG
    func showMomentForScreenshot(_ moment: String) {
        switch moment {
        case "alerts":
            switcher.selectedSegmentIndex = 1
            showSegment()
        case "writing", "writingemotes":
            chatController.raiseKeyboardForScreenshot(emotes: moment == "writingemotes")
        case "activity", "activityperson", "activitythank", "activitytothank", "activitywear":
            openActivity()
            let pose = String(moment.dropFirst("activity".count))
            guard !pose.isEmpty else { break }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                (self?.navigationController?.topViewController as? ActivityViewController)?.poseForScreenshot(pose)
            }
        default:
            session.pose(moment)
        }
    }
    #endif
}
