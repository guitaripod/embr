import UIKit
import AudioToolbox
import Combine
import EmbrCore
import MidgarCore
import MidgarUI

@MainActor
protocol ChatViewControllerDelegate: AnyObject {
    func chatViewController(_ controller: ChatViewController, didTapUsername user: ChatUser)
    func chatViewController(_ controller: ChatViewController, didTapEmote emote: Emote)
    func chatViewController(_ controller: ChatViewController, didTapLink url: URL)
    func chatViewController(_ controller: ChatViewController, didRequestReplyTo message: ChatMessage)
    func chatViewControllerDidRequestLogin(_ controller: ChatViewController)
    func chatViewController(_ controller: ChatViewController, isComposing: Bool)
    func chatViewControllerWillCompose(_ controller: ChatViewController)
}

extension ChatViewControllerDelegate {
    func chatViewController(_ controller: ChatViewController, isComposing: Bool) {}
    func chatViewControllerWillCompose(_ controller: ChatViewController) {}
}

@MainActor
final class ChatViewController: UIViewController {
    weak var delegate: ChatViewControllerDelegate?

    let viewModel: ChatViewModel
    let images: ImageLoading
    let isAnonymous: Bool
    let isReadOnly: Bool
    let currentUserLogin: String?
    let broadcasterLogin: String?
    /// The page a message shared from this chat leads to; without one no message is offered as a picture.
    var pageToShare: ((ChatMessage) -> SharePage)?
    var canModerate = false {
        didSet { composerIfLoaded?.isExemptFromSlowMode = canModerate }
    }
    private(set) var composerIfLoaded: ChatInputView?

    /// Where the composer sits: in the chat, folded into the tab bar's accessory while the viewer is not writing, or
    /// out of sight at the chat's foot, which runs to the bottom of the screen. Folded either way, it opens above the
    /// keyboard once they start.
    enum ComposerDock {
        case inline
        case tabAccessory
        case foot
    }

    private(set) var composerDock: ComposerDock = .inline
    /// Whether the composer stays out of sight until the viewer starts writing, as over a full-screen picture.
    private(set) var hidesIdleComposer = false
    /// Told when what the folded composer shows changed: the placeholder, an unsent draft, or signing in.
    var onComposerSummaryChanged: (() -> Void)?
    var composerOpen = false
    private var floatingGeometry: (inset: CGFloat, height: CGFloat) = (20, 48)
    var dockedBottom: NSLayoutConstraint?
    var foldedBottom: NSLayoutConstraint?
    var foldedOverKeyboard: NSLayoutConstraint?
    var barOnFoot: NSLayoutConstraint?
    var listAboveBar: NSLayoutConstraint?
    var listToScreenBottom: NSLayoutConstraint?
    private var chatTap: UITapGestureRecognizer?
    var tapFoundListMoving = false
    /// Where the composer was as the finger came down. The chat and the message under the finger both hear a tap, in either
    /// order, and the chat's opens the composer: asked only then, the message took the same tap for one on an open chat and
    /// brought up a card or a thread over the keyboard.
    var touchBeganAtFoot: Bool?
    var pullBeganAtNewest = false
    var pullArmed = false
    var pullTicked = false
    var pullOpensComposer = false
    var writeDragBeganAtNewest = false
    var writeDragEndedAt: CFTimeInterval = 0
    var settlesAtNewest = false
    var pillRoom: CGFloat = 0
    var footCard: UIView?
    var lastListBottom: CGFloat?
    private let animator = EmoteAnimator.shared
    var messageLift: MessageMenuLift?
    var beamView: ChatBeamView?
    var beamChoice: ChatBeam?

    private(set) var collectionView: UICollectionView!
    private(set) var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private(set) var rowsByID: [String: ChatRow] = [:]
    private(set) var appliedRows: [ChatRow] = []
    lazy var composer = ChatInputView(images: images)
    lazy var guestBar = GuestChatBar()
    private let statusBar = ConnectionStatusBar()
    let newMessagesPill = NewMessagesPill()
    let lookTastePill = LookTastePill()
    let pastPill = PastChatPill()
    let moderationBar = ModerationBar()
    var composerKeyboardBottom: NSLayoutConstraint?
    var composerUnderKeyboard: NSLayoutConstraint?
    var keyboardAnchor: KeyboardAnchorView?
    var foot = FootMotion()
    private var moderationBarHeight: NSLayoutConstraint?
    let searchField = UISearchTextField()
    private let emptyLabel = UILabel()
    var backdrop: ChatBackdropView?
    var standsOnPage = false

    private var cancellables = Set<AnyCancellable>()
    var isPaused = false
    private(set) var searchShown = false
    private var lastContentOffsetY: CGFloat = 0
    private var fastScroll = false

    private(set) var catalog = EmoteCatalog() {
        didSet { emoteIndex = Self.suggestionIndex(for: catalog) }
    }
    private(set) var emoteIndex: [(key: String, emote: Emote)] = []
    private(set) var chatterIndex: [String: String] = [:]
    private static let chatterIndexCap = 2000
    private var lastLayoutWidth: CGFloat = 0
    private var lastHighlightAlert = Date.distantPast
    private var lastMomentTap = Date.distantPast

    /// Goes back to the moment the streamer read a message, on a page that can.
    var hearAgain: ((ReadAloud) -> (() -> Void)?)?
    /// Told when the viewer reads a chat shown as it was back to nearly its oldest message.
    var onReadsPastBack: (() -> Void)?
    /// Told the newest message as it lands, which the one-line ticker of a full-screen stream shows.
    var onNewestMessage: ((ChatMessage) -> Void)?

    var newestVisibleMessage: ChatMessage? {
        appliedRows.last { $0.message.moderation == .visible }?.message
    }

    func newestVisibleMessages(_ count: Int) -> [ChatMessage] {
        Array(appliedRows.lazy.filter { $0.message.moderation == .visible }.suffix(count).map(\.message))
    }

    init(
        viewModel: ChatViewModel,
        images: ImageLoading = AppContainer.shared.images,
        isAnonymous: Bool,
        currentUserLogin: String? = nil,
        broadcasterLogin: String? = nil,
        readOnly: Bool = false
    ) {
        self.viewModel = viewModel
        self.images = images
        self.isAnonymous = isAnonymous
        self.isReadOnly = readOnly
        self.currentUserLogin = currentUserLogin
        self.broadcasterLogin = broadcasterLogin
        super.init(nibName: nil, bundle: nil)
        if !readOnly, !isAnonymous, let me = currentUserLogin?.lowercased(), me == broadcasterLogin?.lowercased() {
            canModerate = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setUpCollectionView()
        setUpDataSource()
        setUpOverlays()
        setUpInput()
        setUpReconnectObservers()
        bind()
        viewModel.start()
    }

    private func setUpReconnectObservers() {
        statusBar.onTapReconnect = { [weak self] in
            Haptics.selection()
            self?.viewModel.wake()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleForegroundWake),
            name: UIApplication.didBecomeActiveNotification, object: nil
        )
        NetworkMonitor.shared.restored
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.viewModel.wake() }
            .store(in: &cancellables)
    }

    @objc private func handleForegroundWake() {
        viewModel.wake()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !isAnonymous && !isReadOnly { composer.setEmoteKeyboardPageLeading(foldPageLeading) }
        applyListInsets()
        let width = collectionView.bounds.width
        guard width > 0, width != lastLayoutWidth else { return }
        lastLayoutWidth = width
        viewModel.updateWidth(width)
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// Where the page this chat is on begins when the device is open like a book and the chat sits
    /// on the page after the fold; zero when there is no fold or the chat does not start beyond it.
    private var foldPageLeading: CGFloat {
        guard let window = view.window, case .vertical(_, let maxX)? = Fold.region(in: window),
              view.convert(view.bounds, to: window).minX >= maxX - 1 else { return 0 }
        return maxX
    }

    func endSession() {
        viewModel.stop()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        composerIfLoaded?.lowerEmoteKeyboard()
        super.viewWillTransition(to: size, with: coordinator)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        view.endEditing(true)
    }

    /// Puts the keyboard away, as when the chat leaves the screen while the viewer is writing.
    func endComposing() {
        view.endEditing(true)
    }

    #if DEBUG
    /// Opens the moderator's queue, for a screenshot.
    func presentModerationQueueForScreenshot() {
        presentModerationQueue()
    }

    /// Opens the card of the newest emote in chat, for a screenshot.
    func presentEmoteCardForScreenshot() {
        let emote = appliedRows.reversed().lazy.compactMap { $0.laidOut?.emotePlacements.first?.emote }.first
        guard let emote else { return }
        presentEmoteCard(emote)
    }

    /// Opens the card of whoever wrote the newest message, or of the named chatter, for a screenshot.
    func presentUserCardForScreenshot(login: String?) {
        let me = currentUserLogin?.lowercased()
        let pick = appliedRows.reversed().first { row in
            let author = row.message.author.login.lowercased()
            return login.map { author == $0.lowercased() } ?? (author != me)
        }
        guard let row = pick else { return }
        canModerate = canModerate || ScreenshotHarness.moderates
        presentUserCard(for: row.message.author, message: row.message)
    }

    /// Taps a composer button through hit-testing, for checking it responds.
    func tapComposerForTesting(_ control: String) -> Bool {
        composer.tapForTesting(control)
    }

    /// Types a draft and starts a reply to the newest message, for a screenshot of the composer at work.
    func composeForScreenshot(draft: String?, reply: Bool) {
        if reply, let row = appliedRows.last(where: { $0.message.notice == nil }) {
            beginReply(to: row.message)
        }
        if let draft { composer.typeForScreenshot(draft) }
    }

    /// Brings up the system keyboard, or the emote keyboard, for a screenshot of the composer.
    func raiseKeyboardForScreenshot(emotes: Bool, raised: Bool = false) {
        guard !isAnonymous else { return }
        if emotes {
            composer.showEmoteKeyboardForScreenshot(raised: raised)
        } else {
            _ = composer.becomeFirstResponder()
        }
    }
    #endif

    var debugLayout: String {
        "\(collectionView.frame) off=\(collectionView.contentOffset) size=\(collectionView.contentSize) rows=\(appliedRows.count) guest=\(guestBar.frame) comp=\(composer.frame)"
    }

    var isComposing: Bool {
        !isAnonymous && !isReadOnly && composer.isEditing
    }

    func routeUsernameTap(_ user: ChatUser) {
        delegate?.chatViewController(self, didTapUsername: user)
    }

    func routeEmoteTap(_ emote: Emote) {
        delegate?.chatViewController(self, didTapEmote: emote)
    }

    func routeLinkTap(_ url: URL) {
        delegate?.chatViewController(self, didTapLink: url)
    }

    /// Whether a name or a reply line under the finger waits for a hold and leaves a quick tap to the chat.
    var placesNeedHold: Bool { touchBeganAtFoot ?? (placement == .foot) }

    /// Whether the chat's own search field is up, so Escape can put it away from the page that hosts the chat.
    var isSearching: Bool { searchShown }

    func dismissSearch() {
        dismissSearchFromKeyboard()
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.transform = CGAffineTransform(scaleX: 1, y: -1)
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .interactive
        collectionView.contentInsetAdjustmentBehavior = .never // duo-audit:ignore the chat insets itself so it runs under the home indicator to the screen's bottom edge
        collectionView.contentInset = UIEdgeInsets(top: ChatMetrics.rowVertical, left: 0, bottom: 0, right: 0)
        let tap = UITapGestureRecognizer(target: self, action: #selector(chatTapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        collectionView.addGestureRecognizer(tap)
        chatTap = tap
        let nameHold = UILongPressGestureRecognizer(target: self, action: #selector(targetHeld(_:)))
        nameHold.minimumPressDuration = 0.35
        nameHold.delegate = self
        collectionView.addGestureRecognizer(nameHold)
        tap.require(toFail: nameHold)

        view.addSubview(collectionView)
        view.addInteraction(UIContextMenuInteraction(delegate: self))

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)
        ])
    }

    private func setUpDataSource() {
        let registration = UICollectionView.CellRegistration<MessageCell, String> { [weak self] cell, _, id in
            guard let self, let row = self.rowsByID[id] else { return }
            self.draw(row, in: cell)
        }
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
    }

    private func draw(_ row: ChatRow, in cell: MessageCell) {
        if let laidOut = row.laidOut {
            cell.configure(with: laidOut, message: row.message, images: images, animator: animator)
        }
        cell.onTapUser = { [weak self] user in
            self?.presentUserCard(for: user, message: row.message)
        }
        cell.needsHold = { [weak self] in self?.placesNeedHold ?? false }
        cell.onTapEmote = { [weak self] emote in
            guard let self else { return }
            self.presentEmoteCard(emote)
            self.delegate?.chatViewController(self, didTapEmote: emote)
        }
        cell.onTapLink = { [weak self] url in
            guard let self else { return }
            self.delegate?.chatViewController(self, didTapLink: url)
        }
        cell.onSwipeReply = isAnonymous || isReadOnly ? nil : { [weak self] in
            guard let self else { return }
            self.delegate?.chatViewController(self, didRequestReplyTo: row.message)
        }
        cell.onTapReadAloud = hearAgain.map { hear in { row.message.readAloud.flatMap(hear)?() } }
        cell.onTapReplyLine = { [weak self, weak cell] in self?.presentThread(for: row.message, from: cell) }
        cell.onShowActions = { [weak self, weak cell] in
            guard let self else { return }
            let sourceRect = cell.map { self.view.convert($0.bounds, from: $0) } ?? .zero
            self.presentMessageActions(for: row.message, sourceRect: sourceRect, cell: cell)
        }
    }

    /// Most chats have their first lines within a moment of opening, so the wait is only put into words once it is one.
    private func showEmptyLabelAfterAMoment() {
        emptyLabel.alpha = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            UIView.animate(withDuration: 0.25) { self?.emptyLabel.alpha = 1 }
        }
    }

    private func setUpOverlays() {
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = isReadOnly
            ? String(localized: "Loading chat replay…")
            : String(localized: "Waiting for messages…")
        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.textAlignment = .center
        view.insertSubview(emptyLabel, belowSubview: collectionView)
        showEmptyLabelAfterAMoment()
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.isHidden = true
        view.addSubview(statusBar)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholder = String(localized: "Search chat")
        searchField.isHidden = true
        searchField.returnKeyType = .search
        searchField.addTarget(self, action: #selector(searchChanged), for: .editingChanged)
        view.addSubview(searchField)

        setUpPills()

        NSLayoutConstraint.activate([
            statusBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            searchField.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: ChatMetrics.rowSpacing),
            searchField.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: ChatMetrics.edge),
            searchField.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -ChatMetrics.edge)
        ])

        view.bringSubviewToFront(statusBar)
    }

    private func setUpInput() {
        if isReadOnly {
            collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor).isActive = true
            pinPills(above: collectionView.bottomAnchor)
            return
        }
        guard !isAnonymous else {
            setUpGuestBar()
            return
        }
        composer.translatesAutoresizingMaskIntoConstraints = false
        composer.delegate = self
        composer.isExemptFromSlowMode = canModerate
        composer.onEditingChanged = { [weak self] editing in
            guard let self else { return }
            if !editing { self.settleIfSwipedAway() }
            if self.foldsIdleComposer, self.composerOpen != editing {
                self.composerOpen = editing
                self.applyComposerPlacement(animated: true)
                if !editing { self.onComposerSummaryChanged?() }
            }
            if editing, self.isPaused { self.returnToNewest() }
            self.delegate?.chatViewController(self, isComposing: editing)
        }
        composer.onWillBeginEditing = { [weak self] in
            guard let self else { return }
            self.delegate?.chatViewControllerWillCompose(self)
        }
        composer.onEmoteKeyboardChanged = { [weak self] showing in
            self?.collectionView.keyboardDismissMode = showing ? .onDrag : .interactive
        }
        wireRaisableEmoteKeyboard()
        composerIfLoaded = composer
        view.addSubview(composer)

        moderationBar.translatesAutoresizingMaskIntoConstraints = false
        moderationBar.isHidden = true
        moderationBar.onOpen = { [weak self] in self?.presentModerationQueue() }
        view.addSubview(moderationBar)
        let barHeight = moderationBar.heightAnchor.constraint(equalToConstant: 0)
        moderationBarHeight = barHeight

        let anchor = KeyboardAnchorView(filling: view)
        anchor.onMove = { [weak self] in self?.keyboardMoves($0) }
        keyboardAnchor = anchor
        let keyboardTop = anchor.keyboardTop
        applyComposerStyle()
        let docked = moderationBar.bottomAnchor.constraint(equalTo: composer.topAnchor)
        dockedBottom = docked
        foldedBottom = moderationBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        foldedBottom?.priority = .defaultHigh
        foldedOverKeyboard = moderationBar.bottomAnchor.constraint(lessThanOrEqualTo: keyboardTop)
        barOnFoot = moderationBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        let aboveBar = collectionView.bottomAnchor.constraint(equalTo: moderationBar.topAnchor)
        listAboveBar = aboveBar
        listToScreenBottom = collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        let keyboardBottom = composer.bottomAnchor.constraint(equalTo: keyboardTop)
        composerKeyboardBottom = keyboardBottom
        composerUnderKeyboard = composer.topAnchor.constraint(equalTo: keyboardTop)
        NSLayoutConstraint.activate([
            composer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            keyboardBottom,
            moderationBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            moderationBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            docked,
            barHeight,
            aboveBar,
            composerWithoutGuide
        ])
        pinPills(above: moderationBar.topAnchor)
        NotificationCenter.default.addObserver(
            self, selector: #selector(voiceOverChanged),
            name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil
        )
        applyComposerPlacement(animated: false)
    }

    /// Keeps the composer at the chat's foot while the keyboard's guide has no place. UIKit takes the guide's place away
    /// when the chat moves to another part of the page, and on a closed iPhone Duo turned on its side gives it back only
    /// with the next keyboard: the composer stood at the top of the full-screen chat with no room for a message under it.
    private var composerWithoutGuide: NSLayoutConstraint {
        let foot = composer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        foot.priority = .defaultLow
        return foot
    }

    /// Whether the viewer can write here, as opposed to watching a replay or reading signed out.
    var canCompose: Bool {
        !isAnonymous && !isReadOnly
    }

    var composerPlaceholder: String {
        canCompose ? composer.placeholderText : String(localized: "Log in to chat")
    }

    var composerDraft: String {
        canCompose ? composer.draftText : ""
    }

    func setComposerDock(_ dock: ComposerDock) {
        guard dock != composerDock else { return }
        composerDock = dock
        guard isViewLoaded else { return }
        composerOpen = composerIfLoaded?.isEditing ?? false
        applyComposerStyle()
        applyComposerPlacement(animated: false)
    }

    /// Keeps the composer, or the sign-in bar, out of sight while the viewer is not writing and gives the chat its
    /// whole height; writing opens the composer above the keyboard as the tab bar's folded one does.
    func setHidesIdleComposer(_ hides: Bool) {
        guard hides != hidesIdleComposer else { return }
        hidesIdleComposer = hides
        guard isViewLoaded else { return }
        composerOpen = composerIfLoaded?.isEditing ?? false
        applyComposerPlacement(animated: false)
    }

    /// The folded composer's side inset and height in this chat's coordinates, so the open composer floats as the same
    /// capsule.
    func setFloatingComposerGeometry(horizontalInset: CGFloat, height: CGFloat) {
        let next = (inset: horizontalInset.rounded(), height: height.rounded())
        guard next != floatingGeometry else { return }
        floatingGeometry = next
        guard isViewLoaded else { return }
        applyComposerStyle()
    }

    private func applyComposerStyle() {
        guard canCompose else { return }
        switch composerDock {
        case .inline: composer.setStyle(.bar)
        case .tabAccessory: composer.setStyle(.floating(horizontalInset: floatingGeometry.inset, height: floatingGeometry.height))
        case .foot: composer.setStyle(.capsule(horizontalInset: ChatMetrics.footComposerInset, height: ChatMetrics.footComposerHeight))
        }
    }

    private func setUpGuestBar() {
        guestBar.translatesAutoresizingMaskIntoConstraints = false
        guestBar.onLogin = { [weak self] in
            guard let self else { return }
            self.delegate?.chatViewControllerDidRequestLogin(self)
        }
        view.addSubview(guestBar)
        let aboveBar = collectionView.bottomAnchor.constraint(equalTo: guestBar.topAnchor)
        dockedBottom = aboveBar
        foldedBottom = collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        NSLayoutConstraint.activate([
            guestBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            guestBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            guestBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            aboveBar
        ])
        pinPills(above: collectionView.bottomAnchor)
        applyComposerPlacement(animated: false)
    }

    private func bind() {
        viewModel.snapshotSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] snapshot in
                MainActor.assumeIsolated { self?.apply(snapshot) }
            }
            .store(in: &cancellables)

        viewModel.connectionSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated { self?.statusBar.update(status) }
            }
            .store(in: &cancellables)

        viewModel.roomStateSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if !self.isAnonymous {
                        self.composer.setRoomState(state)
                        self.onComposerSummaryChanged?()
                    }
                }
            }
            .store(in: &cancellables)

        viewModel.catalogSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] catalog in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.catalog = catalog
                    if !self.isAnonymous { self.composer.setCatalog(catalog) }
                }
            }
            .store(in: &cancellables)

        viewModel.noticeSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notice in
                MainActor.assumeIsolated { self?.statusBar.showNotice(notice) }
            }
            .store(in: &cancellables)
        viewModel.moderationSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] queue in
                MainActor.assumeIsolated { self?.showModeration(queue) }
            }
            .store(in: &cancellables)
        viewModel.replay()
        confirmModeratorStatus()
    }

    /// Turns on moderator actions where Twitch lists the viewer as a moderator, before they have said anything here.
    private func confirmModeratorStatus() {
        guard !canModerate, !isAnonymous, !isReadOnly else { return }
        Task { [weak self] in
            guard let self else { return }
            let channelID = await self.viewModel.channelID
            if await ModerationAccess.shared.moderates(channelID) { self.canModerate = true }
        }
    }

    private func showModeration(_ queue: ModerationQueue) {
        guard !isAnonymous, !isReadOnly else { return }
        let shows = !queue.isEmpty
        moderationBar.show(held: queue.held.count, requests: queue.requests.count, logged: queue.log.count)
        guard shows == moderationBar.isHidden else { return }
        moderationBar.isHidden = !shows
        moderationBarHeight?.constant = shows ? ModerationBar.height : 0
        UIView.animate(withDuration: 0.2) { self.view.layoutIfNeeded() }
    }

    private func presentModerationQueue() {
        Haptics.selection()
        let queue = viewModel.moderation
        let controller = ModerationQueueViewController(viewModel: viewModel, startingWithLog: queue.held.isEmpty && queue.requests.isEmpty)
        let navigation = UINavigationController(rootViewController: controller)
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        SheetShape.prepare(navigation, from: self)
        present(navigation, animated: true)
    }

    func apply(_ next: ChatSnapshot) {
        guard let snapshot = rowsToShow(next) else { return }
        isPaused = snapshot.isPaused
        emptyLabel.isHidden = !snapshot.rows.isEmpty
        if snapshot.rows.isEmpty { emptyLabel.text = emptyText(for: snapshot) }
        if snapshot.relayout, !snapshot.isPaused { setSearchShown(false) }
        if snapshot.relayout || snapshot.rows != appliedRows {
            applyRows(snapshot)
        }
        updatePills(for: snapshot)
        if snapshot.alerts > 0 {
            alertHighlight()
            beamView?.surge()
        }
    }

    /// Hands the rows to the list by id, the cheapest thing for the diffable data source to compare five times a second.
    /// Only messages that arrived since the last batch feed the mention index and the moderator check, and a message
    /// whose moderation or translation changed is redrawn in place.
    private func applyRows(_ snapshot: ChatSnapshot) {
        let isFirstApply = appliedRows.isEmpty
        var fresh = Self.rowsAdded(to: appliedRows, in: snapshot.rows)
        if !isFirstApply, !snapshot.relayout { tapForMoments(in: fresh) }
        if chatterIndex.count > Self.chatterIndexCap * 2 {
            chatterIndex.removeAll(keepingCapacity: true)
            fresh = snapshot.rows[...]
        }
        for row in fresh {
            chatterIndex[row.message.author.login.lowercased()] = row.message.author.displayName
        }
        detectModeratorIfNeeded(fresh)
        if let newest = fresh.last(where: { $0.message.moderation == .visible })?.message {
            onNewestMessage?(newest)
        }
        if !isFirstApply, !snapshot.relayout { beamView?.note(messages: min(fresh.count, 12)) }

        var changed: [String] = []
        var lights: [String: ReadAloud] = [:]
        var next: [String: ChatRow] = [:]
        next.reserveCapacity(snapshot.rows.count)
        for row in snapshot.rows {
            if let old = rowsByID[row.id], old != row {
                changed.append(row.id)
                if old.message.readAloud == nil, let moment = row.message.readAloud { lights[row.id] = moment }
            }
            next[row.id] = row
        }
        rowsByID = next
        appliedRows = snapshot.rows

        var diff = NSDiffableDataSourceSnapshot<Int, String>()
        diff.appendSections([0])
        diff.appendItems(snapshot.rows.reversed().map(\.id), toSection: 0)
        if !snapshot.relayout, !changed.isEmpty {
            let present = Set(dataSource.snapshot().itemIdentifiers)
            diff.reconfigureItems(changed.filter { present.contains($0) })
        }
        let shouldStickToBottom = !snapshot.isPaused
        let finish = { [weak self] in
            guard let self, shouldStickToBottom, self.foot.wait == nil,
                  !self.collectionView.isTracking, !self.collectionView.isDecelerating else { return }
            self.scrollToLatest(animated: false)
        }
        if snapshot.relayout {
            dataSource.applySnapshotUsingReloadData(diff, completion: finish)
        } else {
            dataSource.apply(diff, animatingDifferences: false, completion: finish)
        }
        if !lights.isEmpty { light(lights) }
    }

    /// The rows after the newest one already shown; all of them when the list was replaced.
    private static func rowsAdded(to previous: [ChatRow], in rows: [ChatRow]) -> ArraySlice<ChatRow> {
        guard let newest = previous.last?.id, let index = rows.lastIndex(where: { $0.id == newest }) else { return rows[...] }
        return rows[rows.index(after: index)...]
    }

    /// A haptic and, when the viewer asked for it, a short sound for a message that stands out for them: only while
    /// this chat is on screen and Embr is in front, and at most once every two seconds in a busy chat.
    private func alertHighlight() {
        guard view.window != nil, UIApplication.shared.applicationState == .active,
              Date().timeIntervalSince(lastHighlightAlert) > 2 else { return }
        lastHighlightAlert = Date()
        let settings = SettingsStore.shared.current
        if settings.highlightHapticEnabled { Haptics.notify(.warning) }
        if settings.highlightSoundEnabled { AudioServicesPlaySystemSound(Self.highlightSound) }
    }

    private static let highlightSound: SystemSoundID = 1057

    /// A tap from the Taptic Engine for a raid landing or a gift bomb while the viewer watches this chat: a success
    /// pattern for a raid, a firm tap for gifted subs. Only for messages that just arrived, only while the chat is on
    /// screen with Embr in front, and at most once every ten seconds.
    private func tapForMoments(in rows: ArraySlice<ChatRow>) {
        let recent = Date().addingTimeInterval(-10)
        guard let moment = rows.last(where: { row in
            guard row.message.timestamp > recent, let kind = row.message.notice?.kind else { return false }
            return kind == .raid || kind == .communitySubGift
        })?.message.notice?.kind,
              view.window != nil, UIApplication.shared.applicationState == .active,
              Date().timeIntervalSince(lastMomentTap) > 10 else { return }
        lastMomentTap = Date()
        if moment == .raid {
            Haptics.notify(.success)
        } else {
            Haptics.impact(.medium)
        }
    }

    /// Opens the card for an emote tapped in chat; where the viewer can chat it offers to put the emote in their message.
    private func presentEmoteCard(_ emote: Emote) {
        Haptics.selection()
        let canInsert = !isAnonymous && !isReadOnly
        let card = EmoteCardViewController(emote: emote, images: images, onInsert: canInsert ? { [weak self] emote in
            guard let self else { return }
            EmoteUsage.record(emote)
            self.composer.insertEmote(emote.name)
            self.focusComposer()
        } : nil)
        present(card, animated: true)
    }

    /// Enables moderator actions once the logged-in user is seen wearing a
    /// moderator/broadcaster badge in this channel — avoids showing mod controls
    /// to regular viewers without needing an extra API scope.
    private func detectModeratorIfNeeded(_ rows: ArraySlice<ChatRow>) {
        guard !canModerate, !isAnonymous, !isReadOnly, let me = currentUserLogin?.lowercased() else { return }
        let isMod = rows.contains { row in
            row.message.author.login.lowercased() == me
                && row.message.badges.contains { $0.setID == "moderator" || $0.setID == "broadcaster" }
        }
        if isMod { canModerate = true }
    }

    func jumpToLatest() {
        setSearchShown(false)
        viewModel.setPaused(false)
        scrollToLatest(animated: true)
    }

    @objc private func searchChanged() {
        viewModel.search(searchField.text ?? "")
    }

    /// The chat's search field is not a search bar, so Escape puts it away here before anything else on the page
    /// takes the key.
    override var keyCommands: [UIKeyCommand]? {
        guard searchShown || searchField.isFirstResponder else { return super.keyCommands }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(dismissSearchFromKeyboard))
        escape.discoverabilityTitle = String(localized: "Close Chat Search")
        return (super.keyCommands ?? []) + [escape]
    }

    @objc private func dismissSearchFromKeyboard() {
        guard searchShown || searchField.isFirstResponder else { return }
        view.endEditing(true)
        searchField.text = nil
        viewModel.search("")
        setSearchShown(false)
    }

}

extension ChatViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    /// Notes whether the list was still moving when the finger came down, since that touch stops it rather than
    /// taps the chat.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === chatTap {
            tapFoundListMoving = collectionView.isDecelerating || collectionView.isDragging
            touchBeganAtFoot = placement == .foot
            if placement == .foot { Haptics.prepareImpact(.soft) }
        }
        return true
    }
}

extension ChatViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let width = collectionView.bounds.width
        guard let id = dataSource.itemIdentifier(for: indexPath), let laidOut = rowsByID[id]?.laidOut else {
            return CGSize(width: width, height: 1)
        }
        return CGSize(width: width, height: laidOut.height)
    }

    /// While a turn moves the list UIKit keeps the cells of the old width aside, out of reach of a reload, and shows them
    /// again later without asking for them, so a cell that comes on screen with an old row is drawn anew.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? MessageCell, let id = dataSource.itemIdentifier(for: indexPath), let row = rowsByID[id],
              let laidOut = row.laidOut, !cell.draws(laidOut, of: row.message) else { return }
        draw(row, in: cell)
    }

    /// Reading back pauses the chat a row up from the newest message and resumes it only back at the bottom, so a
    /// finger resting near the bottom does not flick it between the two.
    /// A press that never became a menu leaves no lifted card over a list that is moving.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        messageLift?.remove()
        messageLift = nil
        beginPullToWrite()
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        endPullToWrite()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let delta = abs(scrollView.contentOffset.y - lastContentOffsetY)
        lastContentOffsetY = scrollView.contentOffset.y
        let moving = scrollView.isTracking || scrollView.isDecelerating
        let wasFast = fastScroll
        trackPullToWrite()
        readPastBackIfNeeded()
        fastScroll = moving && delta > 40
        if fastScroll != wasFast {
            animator.isPaused = fastScroll
        }

        let fromBottom = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let userMoved = scrollView.isTracking || scrollView.isDecelerating
        let searching = !(searchField.text ?? "").isEmpty
        if fromBottom <= 4 {
            if isPaused, userMoved || !searching {
                isPaused = false
                setSearchShown(false)
                viewModel.setPaused(false)
            }
        } else if !isPaused, fromBottom > 16, userMoved {
            isPaused = true
            viewModel.setPaused(true)
            setSearchShown(true)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        resumeEmoteAnimation()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        openComposerFromPull()
        endWriteDrag()
        if !decelerate { resumeEmoteAnimation() }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        resumeEmoteAnimation()
    }

    private func resumeEmoteAnimation() {
        fastScroll = false
        animator.isPaused = false
    }

    /// The search field slides in over the top of a paused chat and out again when it resumes, taking its query with
    /// it.
    private func setSearchShown(_ shown: Bool) {
        if !shown, !(searchField.text ?? "").isEmpty {
            searchField.text = nil
            searchField.resignFirstResponder()
        }
        guard shown != searchShown else { return }
        searchShown = shown
        guard view.window != nil, !Motion.reduced else {
            searchField.isHidden = !shown
            searchField.alpha = 1
            searchField.transform = .identity
            return
        }
        if shown, searchField.isHidden {
            searchField.alpha = 0
            searchField.transform = CGAffineTransform(translationX: 0, y: -8)
        }
        searchField.isHidden = false
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.searchField.alpha = shown ? 1 : 0
            self.searchField.transform = shown ? .identity : CGAffineTransform(translationX: 0, y: -8)
        } completion: { _ in
            if !self.searchShown { self.searchField.isHidden = true }
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
    }

    private func presentMessageActions(for message: ChatMessage, sourceRect: CGRect, cell: UIView?) {
        messageActions(for: message, cell: cell).present(from: self, sourceRect: sourceRect)
    }

    func messageActions(for message: ChatMessage, cell: UIView? = nil) -> ChatMessageActions {
        var actions = ChatMessageActions(
            message: message,
            isOwn: message.author.login.lowercased() == currentUserLogin?.lowercased(),
            canChat: canCompose,
            canModerate: canModerate,
            channelLogin: broadcasterLogin,
            viewModel: viewModel,
            onReply: { [weak self] in
                guard let self else { return }
                self.delegate?.chatViewController(self, didRequestReplyTo: message)
            },
            onViewProfile: { [weak self] in self?.presentUserCard(for: message.author, message: message) }
        )
        actions.onHearAgain = message.readAloud.flatMap { hearAgain?($0) }
        actions.onShare = shareAction(for: message)
        if threadID(of: message) != nil {
            actions.onViewThread = { [weak self, weak cell] in self?.presentThread(for: message, from: cell) }
        }
        return actions
    }
}
