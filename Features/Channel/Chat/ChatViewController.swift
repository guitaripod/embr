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
    var canModerate = false {
        didSet { composerIfLoaded?.isExemptFromSlowMode = canModerate }
    }
    private var composerIfLoaded: ChatInputView?

    /// Where the composer sits: in the chat, folded into the tab bar's accessory while the viewer is not writing, or
    /// out of sight at the chat's foot, which runs to the bottom of the screen. Folded either way, it opens above the
    /// keyboard once they start.
    enum ComposerDock {
        case inline
        case tabAccessory
        case foot
    }

    /// What holds the bottom of the chat right now: the open composer, the safe area while the composer is folded
    /// elsewhere, or nothing at all while it rests at the foot and the list runs to the screen's edge.
    private enum Placement {
        case docked
        case folded
        case foot
    }

    private(set) var composerDock: ComposerDock = .inline
    /// Whether the composer stays out of sight until the viewer starts writing, as over a full-screen picture.
    private(set) var hidesIdleComposer = false
    /// Told when what the folded composer shows changed: the placeholder, an unsent draft, or signing in.
    var onComposerSummaryChanged: (() -> Void)?
    private var composerOpen = false
    private var floatingGeometry: (inset: CGFloat, height: CGFloat) = (20, 48)
    private var dockedBottom: NSLayoutConstraint?
    private var foldedBottom: NSLayoutConstraint?
    private var barOnFoot: NSLayoutConstraint?
    private var listAboveBar: NSLayoutConstraint?
    private var listToScreenBottom: NSLayoutConstraint?
    private let footFade = MidgarEdgeFade(edge: .bottom, color: Theme.background)
    private var chatTap: UITapGestureRecognizer?
    private var tapFoundListMoving = false
    private var pillRoom: CGFloat = 0
    private var lastListBottom: CGFloat?
    private let animator = EmoteAnimator.shared

    private(set) var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var rowsByID: [String: ChatRow] = [:]
    private(set) var appliedRows: [ChatRow] = []
    lazy var composer = ChatInputView(images: images)
    private lazy var guestBar = GuestChatBar()
    private let statusBar = ConnectionStatusBar()
    private let newMessagesPill = NewMessagesPill()
    private let lookTastePill = LookTastePill()
    let moderationBar = ModerationBar()
    var composerKeyboardBottom: NSLayoutConstraint?
    private var moderationBarHeight: NSLayoutConstraint?
    private let searchField = UISearchTextField()
    private let emptyLabel = UILabel()
    private var backdrop: ChatBackdropView?

    private var cancellables = Set<AnyCancellable>()
    private var isPaused = false
    private var searchShown = false
    private var lastContentOffsetY: CGFloat = 0
    private var fastScroll = false

    private var catalog = EmoteCatalog() {
        didSet { emoteIndex = Self.suggestionIndex(for: catalog) }
    }
    private(set) var emoteIndex: [(key: String, emote: Emote)] = []
    private(set) var chatterIndex: [String: String] = [:]
    private static let chatterIndexCap = 2000
    private var lastLayoutWidth: CGFloat = 0
    private var lastHighlightAlert = Date.distantPast
    private var lastMomentTap = Date.distantPast

    /// Told the newest message as it lands, which the one-line ticker of a full-screen stream shows.
    var onNewestMessage: ((ChatMessage) -> Void)?

    var newestVisibleMessage: ChatMessage? {
        appliedRows.last { $0.message.moderation == .visible }?.message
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

    /// Draws this chat in a style of its own: its page behind the messages, its appearance on everything in the chat,
    /// and its colors, typeface and spacing on every message. Nil draws it as every other chat.
    func applyStyle(_ style: ChatStyle?) {
        loadViewIfNeeded()
        if style != nil, backdrop == nil {
            let page = ChatBackdropView(frame: view.bounds)
            page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.insertSubview(page, at: 0)
            backdrop = page
        }
        backdrop?.show(style)
        view.overrideUserInterfaceStyle = style?.interfaceStyle ?? .unspecified
        viewModel.setStyle(style)
    }

    func endSession() {
        viewModel.stop()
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

    /// Taps the chat where a thumb would, just above its newest line near the trailing edge, through the same path
    /// a finger takes, and says what the composer did.
    func tapChatForTesting() -> String {
        let line = view.convert(CGPoint(x: view.bounds.maxX - 24, y: moderationBar.frame.minY - 10), to: collectionView)
        let wasOpen = composerOpen
        let opened = handleChatTap(at: line, listWasMoving: collectionView.isDecelerating || collectionView.isDragging)
        if opened { return "opened" }
        return wasOpen ? "closed" : "stayed"
    }

    /// Reads the chat back by some points, as a finger would, so the lines past the foot show their fade.
    func readBackForScreenshot(points: CGFloat) {
        isPaused = true
        viewModel.setPaused(true)
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.contentInset.top + points), animated: false)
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
        collectionView.contentInsetAdjustmentBehavior = .never // duo-audit:ignore the chat insets itself so its newest line rests on the safe area's edge and older lines run under the home indicator
        collectionView.contentInset = UIEdgeInsets(top: ChatMetrics.rowVertical, left: 0, bottom: 0, right: 0)
        let tap = UITapGestureRecognizer(target: self, action: #selector(chatTapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        collectionView.addGestureRecognizer(tap)
        chatTap = tap

        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func setUpDataSource() {
        let registration = UICollectionView.CellRegistration<MessageCell, String> { [weak self] cell, _, id in
            guard let self, let row = self.rowsByID[id] else { return }
            if let laidOut = row.laidOut {
                cell.configure(with: laidOut, message: row.message, images: self.images, animator: self.animator)
            }
            cell.onTapUser = { [weak self] user in
                self?.presentUserCard(for: user, message: row.message)
            }
            cell.onTapEmote = { [weak self] emote in
                guard let self else { return }
                self.presentEmoteCard(emote)
                self.delegate?.chatViewController(self, didTapEmote: emote)
            }
            cell.onTapLink = { [weak self] url in
                guard let self else { return }
                self.delegate?.chatViewController(self, didTapLink: url)
            }
            cell.onSwipeReply = self.isAnonymous || self.isReadOnly ? nil : { [weak self] in
                guard let self else { return }
                self.delegate?.chatViewController(self, didRequestReplyTo: row.message)
            }
            cell.onTapReplyLine = { [weak self, weak cell] in self?.presentThread(for: row.message, from: cell) }
            cell.onShowActions = { [weak self, weak cell] in
                guard let self else { return }
                let sourceRect = cell.map { self.view.convert($0.bounds, from: $0) } ?? .zero
                self.presentMessageActions(for: row.message, sourceRect: sourceRect, cell: cell)
            }
        }
        dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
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

        newMessagesPill.translatesAutoresizingMaskIntoConstraints = false
        newMessagesPill.isHidden = true
        newMessagesPill.onTap = { [weak self] in self?.jumpToLatest() }
        view.addSubview(newMessagesPill)

        lookTastePill.translatesAutoresizingMaskIntoConstraints = false
        lookTastePill.onKeep = { [weak self] in self?.presentFittingRoom() }
        lookTastePill.onShownChange = { [weak self] _ in self?.applyPillRoom() }
        view.addSubview(lookTastePill)
        applyPillRoom()

        NSLayoutConstraint.activate([
            statusBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            searchField.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: ChatMetrics.rowSpacing),
            searchField.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: ChatMetrics.edge),
            searchField.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -ChatMetrics.edge),

            lookTastePill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            newMessagesPill.centerXAnchor.constraint(equalTo: view.centerXAnchor)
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
            if editing, self.isPaused { self.jumpToLatest() }
            if self.foldsIdleComposer, self.composerOpen != editing {
                self.composerOpen = editing
                self.applyComposerPlacement(animated: true)
                if !editing { self.onComposerSummaryChanged?() }
            }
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

        setUpFootFade()
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        applyComposerStyle()
        let docked = moderationBar.bottomAnchor.constraint(equalTo: composer.topAnchor)
        dockedBottom = docked
        foldedBottom = moderationBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        barOnFoot = moderationBar.bottomAnchor.constraint(equalTo: footFade.topAnchor)
        let aboveBar = collectionView.bottomAnchor.constraint(equalTo: moderationBar.topAnchor)
        listAboveBar = aboveBar
        listToScreenBottom = collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        let keyboardBottom = composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        composerKeyboardBottom = keyboardBottom
        NSLayoutConstraint.activate([
            composer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardBottom,
            moderationBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            moderationBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            docked,
            barHeight,
            aboveBar
        ])
        pinPills(above: moderationBar.topAnchor)
        NotificationCenter.default.addObserver(
            self, selector: #selector(voiceOverChanged),
            name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil
        )
        applyComposerPlacement(animated: false)
    }

    /// The band past the safe area's bottom edge where lines read back blur and fade away while the composer rests at
    /// the foot; never less than a finger's width of fade on a screen with no home indicator.
    private func setUpFootFade() {
        footFade.translatesAutoresizingMaskIntoConstraints = false
        footFade.isHidden = true
        view.insertSubview(footFade, aboveSubview: collectionView)
        let onSafeArea = footFade.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        onSafeArea.priority = .defaultHigh
        NSLayoutConstraint.activate([
            footFade.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footFade.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footFade.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            footFade.heightAnchor.constraint(greaterThanOrEqualToConstant: ChatMetrics.footFadeMinimum),
            onSafeArea
        ])
    }

    /// The pills ride just above wherever the newest line rests.
    private func pinPills(above anchor: NSLayoutYAxisAnchor) {
        NSLayoutConstraint.activate([
            lookTastePill.bottomAnchor.constraint(equalTo: anchor, constant: -ChatMetrics.edge),
            newMessagesPill.bottomAnchor.constraint(equalTo: anchor, constant: -ChatMetrics.edge)
        ])
    }

    @objc private func voiceOverChanged() {
        guard composerDock == .foot, !composerOpen else { return }
        applyComposerPlacement(animated: false)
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

    /// VoiceOver keeps the composer in sight at the foot: a tap on the chat is how it opens there, and VoiceOver
    /// does not tap the chat.
    private var foldsIdleComposer: Bool {
        switch composerDock {
        case .inline: hidesIdleComposer
        case .tabAccessory: true
        case .foot: !UIAccessibility.isVoiceOverRunning
        }
    }

    private var placement: Placement {
        guard canCompose, foldsIdleComposer, !composerOpen else { return .docked }
        return composerDock == .foot ? .foot : .folded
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

    /// Opens the composer above the keyboard, on the emote keyboard when asked; signed out it asks to log in instead.
    /// The composer's move is committed before the keyboard is asked for, so its spring is already running while
    /// UIKit takes an older iPhone some 40 ms of main thread to bring the keyboard.
    func focusComposer(emotes: Bool = false) {
        guard canCompose else {
            if isAnonymous { delegate?.chatViewControllerDidRequestLogin(self) }
            return
        }
        if foldsIdleComposer, !composerOpen {
            composerOpen = true
            applyComposerPlacement(animated: true)
            CATransaction.flush()
        }
        if emotes {
            composer.beginWithEmotes()
        } else {
            _ = composer.becomeFirstResponder()
        }
        if composerOpen, !composer.isEditing {
            composerOpen = false
            applyComposerPlacement(animated: true)
        }
    }

    /// Folded, the composer gives the chat's bottom edge to the tab bar's accessory, or to the foot, where the list
    /// runs to the screen's edge with its newest line on the safe area's; open, the composer rides the keyboard and
    /// the chat ends at its top. The sign-in bar stays at the foot, the only way in to chat while signed out.
    private func applyComposerPlacement(animated: Bool) {
        guard !isReadOnly else { return }
        if isAnonymous {
            let hidesBar = composerDock == .tabAccessory || hidesIdleComposer
            guestBar.isHidden = hidesBar
            dockedBottom?.isActive = !hidesBar
            foldedBottom?.isActive = hidesBar
            return
        }
        let target = placement
        let constraints: [(NSLayoutConstraint?, Bool)] = [
            (dockedBottom, target == .docked),
            (foldedBottom, target == .folded),
            (barOnFoot, target == .foot),
            (listAboveBar, target != .foot),
            (listToScreenBottom, target == .foot)
        ]
        for (constraint, active) in constraints where !active { constraint?.isActive = false }
        for (constraint, active) in constraints where active { constraint?.isActive = true }
        footFade.isHidden = composerDock != .foot
        updateFootBlur()
        let opens = target == .docked
        if opens { composer.isHidden = false }
        guard animated, view.window != nil, !Motion.reduced else {
            composer.alpha = opens ? 1 : 0
            composer.transform = .identity
            view.layoutIfNeeded()
            applyListInsets()
            if !opens { composer.isHidden = true }
            return
        }
        ComposerReveal.run(composer, opens: opens, layout: {
            self.view.layoutIfNeeded()
            self.applyListInsets()
        }, completion: { [weak self] in
            guard let self, self.placement != .docked else { return }
            self.composer.isHidden = true
        })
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
            guestBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            aboveBar
        ])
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
                    self.statusBar.update(roomState: state)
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

    /// Keeps the newest line clear of the look pill.
    private func applyPillRoom() {
        pillRoom = lookTastePill.reservesRoom ? lookTastePill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height + ChatMetrics.edge : 0
        applyListInsets()
    }

    /// The list runs upside down, so its top inset is the chat's foot: room under the newest line for the look pill
    /// and, while the composer rests at the foot, everything from the safe area's edge (or the moderation bar on it)
    /// down to the screen's, where lines read back fade away. Its bottom inset keeps the oldest lines clear of the
    /// safe area over the chat's top. A list at its newest line stays there as the foot moves; one being read back
    /// keeps the line in view where it was while the list's bottom edge moves under it. A finger on the list, or a
    /// list still moving from one, is left alone.
    private func applyListInsets() {
        guard let collectionView else { return }
        defer { updateFootBlur() }
        let resting = placement == .foot ? max(0, view.bounds.maxY - moderationBar.frame.minY) : 0
        let foot = ChatMetrics.rowVertical + pillRoom + resting
        let far = view.safeAreaInsets.top
        let listBottom = collectionView.frame.maxY
        let moved = lastListBottom.map { listBottom - $0 } ?? 0
        lastListBottom = listBottom
        let current = collectionView.contentInset
        let atNewest = collectionView.contentOffset.y <= -current.top + 1
        if current.top != foot || current.bottom != far {
            let insets = UIEdgeInsets(top: foot, left: 0, bottom: far, right: 0)
            collectionView.contentInset = insets
            collectionView.verticalScrollIndicatorInsets = insets
        }
        let offset = collectionView.contentOffset.y
        guard !collectionView.isTracking, !collectionView.isDecelerating else { return }
        if atNewest || !isPaused {
            if offset != -foot { collectionView.contentOffset.y = -foot }
        } else if abs(moved) > 0.5 {
            collectionView.contentOffset.y = max(-foot, offset - moved)
        }
    }

    /// The foot's blur shows only as far as lines have slid under it: at rest the band is the page's own colour and
    /// cannot be seen, and reading back frosts each line as it goes.
    private func updateFootBlur() {
        guard let collectionView, placement == .foot, !footFade.isHidden, footFade.bounds.height > 0 else {
            footFade.blurAmount = 0
            return
        }
        let inset = collectionView.contentInset.top
        let fromNewest = collectionView.contentOffset.y + inset
        let newestEdge = collectionView.frame.maxY - inset + fromNewest
        footFade.blurAmount = (newestEdge - footFade.frame.minY) / footFade.bounds.height
    }

    /// The fitting room, from the look being tried on in this chat.
    private func presentFittingRoom() {
        present(SupporterViewController.sheet(placement: .feature), animated: true)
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

    private func apply(_ snapshot: ChatSnapshot) {
        isPaused = snapshot.isPaused
        emptyLabel.isHidden = !snapshot.rows.isEmpty
        if snapshot.rows.isEmpty {
            let query = (searchField.text ?? "").trimmingCharacters(in: .whitespaces)
            emptyLabel.text = !query.isEmpty
                ? String(localized: "No messages match “\(query)”")
                : isReadOnly ? String(localized: "Loading chat replay…") : String(localized: "Waiting for messages…")
        }
        if snapshot.relayout || snapshot.rows != appliedRows {
            applyRows(snapshot)
        }

        if snapshot.isPaused, snapshot.newCount > 0 {
            newMessagesPill.setCount(snapshot.newCount)
            newMessagesPill.setShown(true)
            lookTastePill.givesWay = true
        } else {
            newMessagesPill.setShown(false)
            lookTastePill.givesWay = false
        }
        if snapshot.alerts > 0 { alertHighlight() }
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

        var changed: [String] = []
        var next: [String: ChatRow] = [:]
        next.reserveCapacity(snapshot.rows.count)
        for row in snapshot.rows {
            if let old = rowsByID[row.id],
               old.message.moderation != row.message.moderation || old.message.translation != row.message.translation {
                changed.append(row.id)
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
            guard let self, shouldStickToBottom, !self.collectionView.isTracking, !self.collectionView.isDecelerating else { return }
            self.scrollToLatest(animated: false)
        }
        if snapshot.relayout {
            dataSource.applySnapshotUsingReloadData(diff, completion: finish)
        } else {
            dataSource.apply(diff, animatingDifferences: false, completion: finish)
        }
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

    private func scrollToLatest(animated: Bool) {
        guard collectionView.numberOfSections > 0, collectionView.numberOfItems(inSection: 0) > 0 else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: animated)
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

    private func jumpToLatest() {
        setSearchShown(false)
        viewModel.setPaused(false)
        scrollToLatest(animated: true)
    }

    @objc private func searchChanged() {
        viewModel.search(searchField.text ?? "")
    }

    @objc private func chatTapped(_ tap: UITapGestureRecognizer) {
        let listWasMoving = tapFoundListMoving
        tapFoundListMoving = false
        handleChatTap(at: tap.location(in: collectionView), listWasMoving: listWasMoving)
    }

    /// A tap on the chat opens the composer resting at the foot, or else puts the keyboard away.
    @discardableResult
    private func handleChatTap(at point: CGPoint, listWasMoving: Bool) -> Bool {
        guard opensComposer(at: point, listWasMoving: listWasMoving) else {
            foldComposerAhead()
            view.endEditing(true)
            return false
        }
        focusComposer()
        return true
    }

    /// Folds the composer before the keyboard is put away, as `focusComposer` opens it before asking for one.
    private func foldComposerAhead() {
        guard foldsIdleComposer, composerOpen, composer.isEditing else { return }
        composerOpen = false
        applyComposerPlacement(animated: true)
        onComposerSummaryChanged?()
        CATransaction.flush()
    }

    /// A tap on the chat at its newest line opens the composer resting at the foot, unless it landed on something a
    /// message answers itself (a name, an emote, a link, a reply's thread), stopped a scroll, or came while the
    /// viewer reads back or searches.
    private func opensComposer(at point: CGPoint, listWasMoving: Bool) -> Bool {
        guard placement == .foot, !listWasMoving, !isPaused, !searchShown, !searchField.isFirstResponder else { return false }
        if let path = collectionView.indexPathForItem(at: point),
           let cell = collectionView.cellForItem(at: path) as? MessageCell,
           cell.acts(at: cell.contentView.convert(point, from: collectionView)) {
            return false
        }
        return true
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

    /// Reading back pauses the chat a row up from the newest message and resumes it only back at the bottom, so a
    /// finger resting near the bottom does not flick it between the two.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let delta = abs(scrollView.contentOffset.y - lastContentOffsetY)
        lastContentOffsetY = scrollView.contentOffset.y
        let moving = scrollView.isTracking || scrollView.isDecelerating
        let wasFast = fastScroll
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
        updateFootBlur()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        resumeEmoteAnimation()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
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

    /// A secondary click and a long press open the same menu, exactly where the message sits.
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              collectionView === self.collectionView,
              let id = dataSource.itemIdentifier(for: indexPath),
              let row = rowsByID[id] else { return nil }
        let cell = collectionView.cellForItem(at: indexPath)
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { [weak self, weak cell] _ in
            guard let self else { return nil }
            return self.messageActions(for: row.message, cell: cell).menu(from: self)
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration: UIContextMenuConfiguration, highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        messageMenuPreview(for: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration: UIContextMenuConfiguration, dismissalPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        messageMenuPreview(for: indexPath)
    }

    private func messageMenuPreview(for indexPath: IndexPath) -> UITargetedPreview? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? MessageCell else { return nil }
        return MessageMenuPreview.make(for: cell, in: view)
    }

    private func presentMessageActions(for message: ChatMessage, sourceRect: CGRect, cell: UIView?) {
        messageActions(for: message, cell: cell).present(from: self, sourceRect: sourceRect)
    }

    private func messageActions(for message: ChatMessage, cell: UIView? = nil) -> ChatMessageActions {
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
        if threadID(of: message) != nil {
            actions.onViewThread = { [weak self, weak cell] in self?.presentThread(for: message, from: cell) }
        }
        return actions
    }
}
