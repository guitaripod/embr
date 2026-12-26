import AVKit
import Combine
import UIKit
import EmbrCore

/// The stream a viewer left behind, on glass that grows out of the tab bar so it keeps playing while they browse the app:
/// open with its picture and the last few lines of its chat, or folded to a line. It is the same player and the same chat
/// the channel page used. A tap or a pull up past its open size reopens the page on that very stream, a pull down folds it
/// and, folded, puts it back into the bar for good.
@MainActor
final class FloatingPlayerController: UIViewController {
    var onExpand: (() -> Void)?
    /// Told inside the animation that changes how much of the rooms the player covers.
    var onCover: (() -> Void)?
    /// Asked for the place to stand on as the player is about to appear, while the page it comes from is still leaving.
    var onArrive: (() -> Void)?

    private static let button: CGFloat = 38
    private static let buttonGap: CGFloat = 8
    /// How long the still stays over the stream's own picture once that has moved in, which takes it a frame or two.
    private static let stillStays: TimeInterval = 0.1

    private var dock = FloatingPlayerDock()
    private var shape = FloatingPlayerShape(width: 0, chat: 0)
    private var pulledFrom: CGFloat = 0
    private var ticked = false
    /// How much of the player stands above the tab bar right now.
    private var height: CGFloat = 0
    private let store: SettingsStore

    private let glass: UIVisualEffectView
    private let content = UIView()
    private let grabber = UIView()
    private let slot = UIView()
    private let avatarView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let words = UIStackView()
    private let liveDot = UIView()
    private let nameLabel = UILabel()
    private let titleLabel = UILabel()
    private let buttons = UIStackView()
    private let playButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private lazy var chatView = FloatingChatView(
        viewer: { PlaybackSession.shared.chat?.viewer },
        catalogs: { PlaybackSession.shared.chat.map { ($0.model.catalog, $0.model.badgeCatalog) } ?? (EmoteCatalog(), BadgeCatalog()) }
    )

    private var leading: NSLayoutConstraint?
    private var trailing: NSLayoutConstraint?
    private var bottom: NSLayoutConstraint?
    private var tall: NSLayoutConstraint?
    private lazy var contentFoot = content.bottomAnchor.constraint(equalTo: view.bottomAnchor)
    private lazy var pictureWidth = slot.widthAnchor.constraint(equalToConstant: FloatingPlayerShape.foldedPicture.width)
    private lazy var wordsTop = words.topAnchor.constraint(equalTo: slot.topAnchor)
    private lazy var wordsTrailing = words.trailingAnchor.constraint(equalTo: content.trailingAnchor)
    private lazy var buttonsMiddle = buttons.centerYAnchor.constraint(equalTo: slot.topAnchor)
    private lazy var chatHeight = chatView.heightAnchor.constraint(equalToConstant: 0)

    /// The stream's player, and once its page has let go of it the same one with its picture in here.
    private var followed: VideoViewController?
    private(set) var attached: VideoViewController?
    /// What the stream showed last, in the picture's place whenever the player itself is not: its page still has it, or it
    /// has just gone.
    private var still: UIView? { didSet { if still !== oldValue { oldValue?.removeFromSuperview() } } }
    private var feed: FloatingChatFeed?
    private var stateObservation: AnyCancellable?
    private var catalogObservation: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()
    private var isShown = false
    private var currentTitle = ""

    init(store: SettingsStore = .shared) {
        self.store = store
        glass = Self.makeGlass()
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The tab bar's own material, plain, so the two read as one piece.
    private static func makeGlass() -> UIVisualEffectView {
        let effect: UIVisualEffect
        if #available(iOS 26.0, *) {
            effect = UIGlassEffect(style: .regular)
        } else {
            effect = UIBlurEffect(style: .systemChromeMaterial)
        }
        let view = UIVisualEffectView(effect: effect)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.layer.cornerCurve = .continuous
        view.isUserInteractionEnabled = false
        return view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isHidden = true
        buildContent()
        placeContent()
        addGestures()
        PlaybackSession.shared.changes
            .sink { [weak self] in MainActor.assumeIsolated { self?.sync() } }
            .store(in: &cancellables)
        store.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.takeSettings() } }
            .store(in: &cancellables)
        followViewer()
    }

    /// Whoever signs in or out reads the stream's chat as themselves from then on.
    private func followViewer() {
        AuthService.shared.statePublisher
            .map { state -> String? in if case .authenticated(let user) = state { user.login } else { nil } }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { login in
                MainActor.assumeIsolated {
                    guard let channel = PlaybackSession.shared.channel, PlaybackSession.shared.chat != nil else { return }
                    PlaybackSession.shared.replaceChat(with: .init(model: .live(in: channel.info, viewer: login), viewer: login))
                }
            }
            .store(in: &cancellables)
    }

    private func buildContent() {
        view.addSubview(glass)
        content.clipsToBounds = true
        view.addSubview(content)

        grabber.backgroundColor = .tertiaryLabel
        grabber.layer.cornerRadius = 2
        content.addSubview(grabber)

        slot.backgroundColor = .black
        slot.layer.cornerRadius = 12
        slot.layer.cornerCurve = .continuous
        slot.clipsToBounds = true
        content.addSubview(slot)

        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.isHidden = true
        slot.addSubview(avatarView)

        spinner.color = .white
        spinner.hidesWhenStopped = true
        slot.addSubview(spinner)

        liveDot.backgroundColor = Theme.liveDot
        liveDot.layer.cornerRadius = 3
        nameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nameLabel.textColor = Theme.primaryText
        titleLabel.font = .systemFont(ofSize: 12)
        titleLabel.textColor = Theme.secondaryText
        for label in [nameLabel, titleLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let nameRow = UIStackView(arrangedSubviews: [liveDot, nameLabel])
        nameRow.spacing = 6
        nameRow.alignment = .center
        words.addArrangedSubview(nameRow)
        words.addArrangedSubview(titleLabel)
        words.axis = .vertical
        words.spacing = 1
        words.isAccessibilityElement = true
        words.accessibilityTraits = .button
        content.addSubview(words)

        configureButton(playButton, symbol: "pause.fill", label: String(localized: "Pause"))
        playButton.addAction(UIAction { [weak self] _ in
            Haptics.impact(.light)
            self?.attached?.togglePlayPause()
        }, for: .touchUpInside)
        configureButton(closeButton, symbol: "xmark", label: String(localized: "Close Player"))
        closeButton.addAction(UIAction { [weak self] _ in
            Haptics.impact(.medium)
            self?.dismissSession()
        }, for: .touchUpInside)
        buttons.addArrangedSubview(playButton)
        buttons.addArrangedSubview(closeButton)
        buttons.spacing = Self.buttonGap
        content.addSubview(buttons)
        content.addSubview(chatView)
    }

    private func placeContent() {
        for child in [content, grabber, slot, avatarView, spinner, liveDot, words, buttons, chatView] {
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        contentFoot.priority = .defaultHigh
        let avatarShare = avatarView.heightAnchor.constraint(equalTo: slot.heightAnchor, multiplier: 0.7)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: view.topAnchor),
            glass.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentFoot,

            grabber.topAnchor.constraint(equalTo: content.topAnchor, constant: 5),
            grabber.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            grabber.widthAnchor.constraint(equalToConstant: 32),
            grabber.heightAnchor.constraint(equalToConstant: 4),

            slot.topAnchor.constraint(equalTo: content.topAnchor, constant: FloatingPlayerShape.top),
            slot.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: FloatingPlayerShape.side),
            pictureWidth,
            slot.heightAnchor.constraint(equalTo: slot.widthAnchor, multiplier: 9.0 / 16.0),
            avatarView.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            avatarView.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            avatarView.widthAnchor.constraint(equalTo: avatarView.heightAnchor),
            avatarShare,
            spinner.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            liveDot.widthAnchor.constraint(equalToConstant: 6),
            liveDot.heightAnchor.constraint(equalToConstant: 6),

            words.leadingAnchor.constraint(equalTo: slot.trailingAnchor, constant: 10),
            wordsTop,
            wordsTrailing,
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -FloatingPlayerShape.side),
            buttonsMiddle,

            chatView.topAnchor.constraint(equalTo: slot.bottomAnchor, constant: FloatingPlayerShape.gap),
            chatView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            chatView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            chatHeight
        ])
    }

    private func addGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.delegate = self
        content.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        content.addGestureRecognizer(pan)
        content.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    private func configureButton(_ button: UIButton, symbol: String, label: String) {
        var configuration = UIButton.Configuration.gray()
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = .label.withAlphaComponent(0.1)
        configuration.baseForegroundColor = Theme.primaryText
        configuration.image = Self.symbol(symbol)
        configuration.contentInsets = .zero
        button.configuration = configuration
        button.accessibilityLabel = label
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.button),
            button.heightAnchor.constraint(equalToConstant: Self.button)
        ])
    }

    private static func symbol(_ name: String) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
    }

    /// Keeps the bar in step with the session: a new player is attached, a player taken back by its
    /// page is let go, and an empty session goes back into the tab bar.
    private func sync() {
        guard let player = PlaybackSession.shared.player, let channel = PlaybackSession.shared.channel, carriesSession else {
            detach()
            setShown(false)
            return
        }
        if followed !== player {
            detach()
            follow(player)
        }
        if !PlaybackSession.shared.isUnderFinger, attached !== player { attach(player) }
        view.isUserInteractionEnabled = attached === player
        carryChat(of: channel)
        apply(channel)
        applyState(player.currentState)
        setShown(true)
    }

    /// Whether this window's bar carries the stream: the one it was handed to in, or any when no window was named.
    private var carriesSession: Bool {
        guard let scene = PlaybackSession.shared.scene, let own = view.window?.windowScene else { return true }
        return scene === own
    }

    /// Shows the stream as a still while its page has the picture, and says what the player does.
    private func follow(_ player: VideoViewController) {
        followed = player
        stateObservation = player.player.statePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated { self?.applyState(state) }
            }
        still = makeStill(of: player)
    }

    private func makeStill(of player: VideoViewController) -> UIView? {
        let picture: UIView = player.player.view, size = picture.bounds.size
        guard picture.window != nil, size.width > 0, size.height > 0, let still = picture.snapshotView(afterScreenUpdates: false) else { return nil }
        still.translatesAutoresizingMaskIntoConstraints = false
        slot.insertSubview(still, belowSubview: avatarView)
        let fills = [still.widthAnchor.constraint(equalTo: slot.widthAnchor), still.heightAnchor.constraint(equalTo: slot.heightAnchor)]
        fills.forEach { $0.priority = .defaultHigh }
        NSLayoutConstraint.activate(fills + [
            still.widthAnchor.constraint(equalTo: still.heightAnchor, multiplier: size.width / size.height),
            still.widthAnchor.constraint(lessThanOrEqualTo: slot.widthAnchor),
            still.heightAnchor.constraint(lessThanOrEqualTo: slot.heightAnchor),
            still.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            still.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
        ])
        return still
    }

    private func liftStill() {
        guard let still else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stillStays) { [weak self, weak still] in
            guard let self, self.attached != nil, self.still === still else { return }
            self.still = nil
        }
    }

    private func attach(_ player: VideoViewController) {
        player.setMiniPlayerMode(true)
        addChild(player)
        player.view.translatesAutoresizingMaskIntoConstraints = false
        slot.insertSubview(player.view, at: 0)
        NSLayoutConstraint.activate([
            player.view.topAnchor.constraint(equalTo: slot.topAnchor),
            player.view.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            player.view.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            player.view.bottomAnchor.constraint(equalTo: slot.bottomAnchor)
        ])
        player.didMove(toParent: self)
        attached = player
        if let feed { player.setFloatingChat(feed) }
        liftStill()
        updateAudioAppearance()
    }

    /// Shows the chat that came along, or opens one for a stream whose page was left before it had its own.
    private func carryChat(of channel: PlaybackSession.Channel) {
        guard let chat = PlaybackSession.shared.chat else {
            guard !PlaybackSession.shared.isUnderFinger else { return }
            Task {
                let login = await AuthService.shared.currentUser()?.login
                guard PlaybackSession.shared.channel?.id == channel.id, PlaybackSession.shared.chat == nil else { return }
                PlaybackSession.shared.replaceChat(with: .init(model: .live(in: channel.info, viewer: login), viewer: login))
            }
            return
        }
        guard feed?.chat !== chat.model else { return }
        chatView.clear()
        chatView.show(chat.lines)
        let feed = FloatingChatFeed(chat: chat.model, viewer: chat.viewer, traits: { [weak self] in self?.traitCollection ?? .current }) { [weak self] in
            self?.followed?.pastPlace
        }
        feed.onLines = { [weak self] in self?.chatView.show($0) }
        self.feed = feed
        attached?.setFloatingChat(feed)
        catalogObservation = chat.model.catalogSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.chatView.drawAgain() } }
    }

    private func detach() {
        stateObservation = nil
        catalogObservation = nil
        feed = nil
        followed = nil
        guard let attached else { return }
        if attached.view.superview === slot {
            still = makeStill(of: attached)
            attached.view.removeFromSuperview()
        }
        attached.removeFromParent()
        self.attached = nil
    }

    private func apply(_ channel: PlaybackSession.Channel) {
        nameLabel.text = channel.name
        currentTitle = channel.title
        titleLabel.text = channel.title
        titleLabel.isHidden = channel.title.isEmpty
        avatarView.image = channel.avatar ?? UIImage(systemName: "person.crop.circle.fill")
        words.accessibilityLabel = channel.title.isEmpty
            ? channel.name
            : "\(channel.name), \(channel.title)"
        describeActions()
        updateAudioAppearance()
    }

    private func applyState(_ state: VideoState) {
        let playing = state == .playing
        setPlayButton(playing: playing)
        switch state {
        case .loading, .buffering:
            spinner.startAnimating()
        default:
            spinner.stopAnimating()
        }
        switch state {
        case .ended: titleLabel.text = String(localized: "Stream ended")
        case .error: titleLabel.text = String(localized: "Playback stopped")
        default: titleLabel.text = currentTitle
        }
        liveDot.isHidden = !playing
    }

    private func setPlayButton(playing: Bool) {
        var configuration = playButton.configuration ?? .plain()
        configuration.image = Self.symbol(playing ? "pause.fill" : "play.fill")
        playButton.configuration = configuration
        playButton.accessibilityLabel = playing ? String(localized: "Pause") : String(localized: "Play")
    }

    /// Audio alone has no picture to show, so the channel's avatar stands where it was rather than a black rectangle.
    func updateAudioAppearance() {
        let audioOnly = followed?.isAudioOnly ?? PlaybackSession.shared.isAudioOnly
        avatarView.isHidden = !audioOnly
        slot.backgroundColor = audioOnly ? Theme.surfaceElevated : .black
    }

    @objc private func handleTap() {
        guard attached != nil else { return }
        Haptics.impact(.light)
        onExpand?()
    }

    func dismissSession() {
        PlaybackSession.shared.stop()
    }
}

extension FloatingPlayerController {
    /// How much of a room the player covers above the tab bar once it has come to rest.
    var covers: CGFloat { isShown ? restingHeight : 0 }

    private var isFolded: Bool { store.current.leavingStream == .small }
    var restsOpen: Bool { !isFolded && dock.canOpen(shape) }
    private var restingHeight: CGFloat { restsOpen ? shape.open : shape.folded }

    /// Holds the player to `host`, whose tab bar it grows out of.
    func hang(in host: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        let edges = [
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            view.heightAnchor.constraint(equalToConstant: 0)
        ]
        NSLayoutConstraint.activate(edges)
        (leading, trailing, bottom, tall) = (edges[0], edges[1], edges[2], edges[3])
    }

    /// Moves the player along with the bar it stands on, and to the size there is room for.
    func stand(on next: FloatingPlayerDock) {
        guard next != dock else { return }
        dock = next
        reshape()
    }

    private func reshape() {
        fitShape()
        draw(isShown ? restingHeight : 0)
    }

    /// A stream that plays in here while its viewer goes through the settings shows each of them at once.
    private func takeSettings() {
        fitShape()
        guard isShown, height != restingHeight else { return draw(height) }
        settle(velocity: 0)
    }

    private func fitShape() {
        shape = dock.fitting(store.current.floatingChatLines) { lines in
            FloatingPlayerShape(width: dock.width, chat: FloatingChatView.height(of: lines))
        }
    }

    /// Sets everything that depends on how tall the player stands, so a finger, a spring and a turn all lead through the
    /// same sizes.
    private func draw(_ height: CGFloat) {
        self.height = height
        leading?.constant = dock.left
        trailing?.constant = -dock.right
        bottom?.constant = -dock.bottom
        tall?.constant = dock.base + height
        contentFoot.constant = -dock.base
        round()
        let progress = shape.progress(at: height)
        let picture = shape.picture(at: height)
        pictureWidth.constant = picture.width
        chatHeight.constant = shape.chat
        chatView.alpha = max(0, progress * 2 - 1)
        chatView.isResting = progress == 0
        view.alpha = dock.base > 0 ? 1 : min(1, height / shape.folded)
        titleLabel.numberOfLines = progress > 0.5 ? 2 : 1
        let wordsHeight = words.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        wordsTop.constant = (1 - progress) * max(0, (picture.height - wordsHeight) / 2)
        wordsTrailing.constant = -FloatingPlayerShape.side - (1 - progress) * (Self.button * 2 + Self.buttonGap * 2)
        buttonsMiddle.constant = picture.height / 2 + progress * (picture.height - Self.button) / 2
        avatarView.layer.cornerRadius = picture.height * 0.35
    }

    /// The bar's own corners on glass; on a bar that runs from edge to edge only the upper ones are round.
    private func round() {
        let radius = min(dock.radius, (dock.base + height) / 2)
        if #available(iOS 26.0, *) {
            glass.cornerConfiguration = .corners(radius: .fixed(radius))
        } else {
            glass.layer.cornerRadius = radius
            glass.layer.maskedCorners = dock.isFlush ? [.layerMinXMinYCorner, .layerMaxXMinYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            glass.clipsToBounds = true
        }
    }

    private func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        shown ? appear() : settle(velocity: 0)
    }

    /// Stands there at its size at once, with the rooms already clear of it, so the page a viewer comes back to is complete
    /// from the first frame of the way back and nothing on it moves afterwards. A viewer who would rather see it come has it
    /// rise into the room kept for it.
    private func appear() {
        let rises = store.current.floatingPlayerRisesEnabled && !Motion.reduced
        UIView.performWithoutAnimation {
            view.isHidden = false
            onArrive?()
            draw(rises ? 0 : restingHeight)
            view.superview?.layoutIfNeeded()
            onCover?()
        }
        rises ? settle(velocity: 0) : describeActions()
    }

    /// Springs to the size the player rests at: open, folded, or back into the bar.
    private func settle(velocity: CGFloat) {
        let target = isShown ? restingHeight : 0
        let distance = target - height
        let changes = {
            self.draw(target)
            self.view.superview?.layoutIfNeeded()
            self.onCover?()
        }
        let finish = { [weak self] in
            guard let self, !self.isShown else { return }
            self.view.isHidden = true
            self.still = nil
            self.chatView.clear()
        }
        describeActions()
        guard !Motion.reduced, view.window != nil else {
            changes()
            return finish()
        }
        let speed = abs(distance) > 1 ? min(30, max(-30, -velocity / distance)) : 0
        let spring = UISpringTimingParameters(dampingRatio: isShown ? 0.84 : 1, initialVelocity: CGVector(dx: 0, dy: speed))
        let animator = UIViewPropertyAnimator(duration: isShown ? 0.46 : 0.32, timingParameters: spring)
        animator.isInterruptible = false
        animator.addAnimations(changes)
        animator.addCompletion { _ in finish() }
        animator.startAnimation()
    }

    func setFolded(_ folded: Bool, velocity: CGFloat = 0) {
        store.update { $0.leavingStream = folded ? .small : .withChat }
        settle(velocity: velocity)
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let canOpen = dock.canOpen(shape)
        let wanted = pulledFrom - recognizer.translation(in: view.superview).y
        switch recognizer.state {
        case .began:
            pulledFrom = height
            ticked = restsOpen
            Haptics.prepareImpact(.light)
        case .changed:
            draw(shape.drawn(wanted, canOpen: canOpen))
            tick(canOpen: canOpen)
        case .ended:
            let velocity = recognizer.velocity(in: view.superview).y
            land(shape.landing(at: wanted, velocity: velocity, wasOpen: restsOpen, canOpen: canOpen), velocity: velocity)
        case .cancelled, .failed:
            settle(velocity: 0)
        default:
            break
        }
    }

    /// A tick as the finger passes from one size into the other.
    private func tick(canOpen: Bool) {
        let opens = canOpen && shape.progress(at: height) > 0.5
        guard opens != ticked else { return }
        ticked = opens
        Haptics.impact(.light)
    }

    private func land(_ landing: FloatingPlayerShape.Landing, velocity: CGFloat) {
        switch landing {
        case .closed:
            Haptics.impact(.medium)
            dismissSession()
        case .folded where restsOpen:
            setFolded(true, velocity: velocity)
        case .open:
            setFolded(false, velocity: velocity)
        case .folded:
            settle(velocity: velocity)
        case .channel:
            settle(velocity: velocity)
            handleTap()
        }
    }

    /// The other size the player can take, in words, for its menu and for VoiceOver.
    var foldAction: (title: String, symbol: String)? {
        guard dock.canOpen(shape) else { return nil }
        return restsOpen
            ? (String(localized: "Hide Chat"), "rectangle.compress.vertical")
            : (String(localized: "Show Chat"), "rectangle.expand.vertical")
    }

    private func describeActions() {
        chatView.accessibilityElementsHidden = !restsOpen
        words.accessibilityCustomActions = foldAction.map { action in
            [UIAccessibilityCustomAction(name: action.title) { [weak self] _ in
                guard let self else { return false }
                self.setFolded(self.restsOpen)
                return true
            }]
        }
    }
}

extension FloatingPlayerController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !touch.isOnControl
    }
}
