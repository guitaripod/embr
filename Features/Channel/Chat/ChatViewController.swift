import UIKit
import AudioToolbox
import Combine
import EmbrCore
import MidgarCore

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

    private let viewModel: ChatViewModel
    private let images: ImageLoading
    private let isAnonymous: Bool
    private let isReadOnly: Bool
    private let currentUserLogin: String?
    private let broadcasterLogin: String?
    private var canModerate = false {
        didSet { composerIfLoaded?.isExemptFromSlowMode = canModerate }
    }
    private var composerIfLoaded: ChatInputView?

    /// Where the composer sits: in the chat, or folded into the tab bar's accessory while the viewer is not writing,
    /// opening above the keyboard when they start.
    enum ComposerDock {
        case inline
        case tabAccessory
    }

    private(set) var composerDock: ComposerDock = .inline
    /// Told when what the folded composer shows changed: the placeholder, an unsent draft, or signing in.
    var onComposerSummaryChanged: (() -> Void)?
    private var composerOpen = false
    private var floatingGeometry: (inset: CGFloat, height: CGFloat) = (20, 48)
    private var dockedBottom: NSLayoutConstraint?
    private var foldedBottom: NSLayoutConstraint?
    private let animator = EmoteAnimator.shared

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var rowsByID: [String: ChatRow] = [:]
    private var appliedRows: [ChatRow] = []
    private lazy var composer = ChatInputView(images: images)
    private lazy var guestBar = GuestChatBar()
    private let statusBar = ConnectionStatusBar()
    private let newMessagesPill = NewMessagesPill()
    private let moderationBar = ModerationBar()
    private var composerKeyboardBottom: NSLayoutConstraint?
    private var moderationBarHeight: NSLayoutConstraint?
    private let searchField = UISearchTextField()
    private let emptyLabel = UILabel()

    private var cancellables = Set<AnyCancellable>()
    private var isPaused = false
    private var searchShown = false
    private var lastContentOffsetY: CGFloat = 0
    private var fastScroll = false

    private var catalog = EmoteCatalog() {
        didSet { emoteIndex = Self.suggestionIndex(for: catalog) }
    }
    private var emoteIndex: [(key: String, emote: Emote)] = []
    private var chatterIndex: [String: String] = [:]
    private static let chatterIndexCap = 2000
    private var lastLayoutWidth: CGFloat = 0
    private var lastHighlightAlert = Date.distantPast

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
        collectionView.contentInsetAdjustmentBehavior = .scrollableAxes
        collectionView.contentInset = UIEdgeInsets(top: ChatMetrics.rowVertical, left: 0, bottom: 0, right: 0)
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboardOnTap))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        collectionView.addGestureRecognizer(dismissTap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleMessageLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        longPress.delegate = self
        collectionView.addGestureRecognizer(longPress)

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
            cell.onShowActions = { [weak self, weak cell] in
                guard let self else { return }
                let sourceRect = cell.map { self.view.convert($0.bounds, from: $0) } ?? .zero
                self.presentMessageActions(for: row.message, sourceRect: sourceRect)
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

        NSLayoutConstraint.activate([
            statusBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            searchField.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: ChatMetrics.rowSpacing),
            searchField.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: ChatMetrics.edge),
            searchField.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -ChatMetrics.edge),

            newMessagesPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            newMessagesPill.bottomAnchor.constraint(equalTo: collectionView.bottomAnchor, constant: -ChatMetrics.edge)
        ])

        view.bringSubviewToFront(statusBar)
    }

    private func setUpInput() {
        if isReadOnly {
            collectionView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor).isActive = true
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
            if self.composerDock == .tabAccessory, self.composerOpen != editing {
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
        composer.emoteKeyboardExpandedHeight = { [weak self] in
            self?.roomForRaisedEmoteKeyboard() ?? 0
        }
        composer.onEmoteKeyboardLift = { [weak self] lift in
            guard let self, let bottom = self.composerKeyboardBottom, bottom.constant != -lift else { return }
            bottom.constant = -lift
            self.view.layoutIfNeeded()
        }
        composerIfLoaded = composer
        view.addSubview(composer)

        moderationBar.translatesAutoresizingMaskIntoConstraints = false
        moderationBar.isHidden = true
        moderationBar.onOpen = { [weak self] in self?.presentModerationQueue() }
        view.addSubview(moderationBar)
        let barHeight = moderationBar.heightAnchor.constraint(equalToConstant: 0)
        moderationBarHeight = barHeight

        view.keyboardLayoutGuide.usesBottomSafeArea = false
        applyComposerStyle()
        let docked = moderationBar.bottomAnchor.constraint(equalTo: composer.topAnchor)
        dockedBottom = docked
        foldedBottom = moderationBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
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
            collectionView.bottomAnchor.constraint(equalTo: moderationBar.topAnchor)
        ])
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
        applyComposerStyle()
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

    /// The room a raised emote keyboard may take: everything under the top of the chat, which sits just under the
    /// picture, except what the composer and the moderation bar need above the keyboard.
    private func roomForRaisedEmoteKeyboard() -> CGFloat {
        guard let window = view.window else { return 0 }
        let chatTop = view.convert(CGPoint.zero, to: window).y
        let bar = moderationBar.isHidden ? 0 : moderationBar.bounds.height
        return window.bounds.height - chatTop - composer.bounds.height - bar
    }

    private func applyComposerStyle() {
        guard canCompose else { return }
        switch composerDock {
        case .inline: composer.setStyle(.bar)
        case .tabAccessory: composer.setStyle(.floating(horizontalInset: floatingGeometry.inset, height: floatingGeometry.height))
        }
    }

    /// Opens the composer above the keyboard, on the emote keyboard when asked; signed out it asks to log in instead.
    func focusComposer(emotes: Bool = false) {
        guard canCompose else {
            if isAnonymous { delegate?.chatViewControllerDidRequestLogin(self) }
            return
        }
        if composerDock == .tabAccessory, !composerOpen {
            composerOpen = true
            applyComposerPlacement(animated: true)
        }
        if emotes {
            composer.beginWithEmotes()
        } else {
            _ = composer.becomeFirstResponder()
        }
    }

    /// Folded, the composer and the sign-in bar give the chat's bottom edge to the tab bar's accessory; open, the
    /// composer rides the keyboard and the chat ends at its top.
    private func applyComposerPlacement(animated: Bool) {
        guard !isReadOnly else { return }
        let folded = composerDock == .tabAccessory && !composerOpen
        if isAnonymous {
            let hidesBar = composerDock == .tabAccessory
            guestBar.isHidden = hidesBar
            dockedBottom?.isActive = !hidesBar
            foldedBottom?.isActive = hidesBar
            return
        }
        dockedBottom?.isActive = !folded
        foldedBottom?.isActive = folded
        if !folded { composer.isHidden = false }
        let changes = {
            self.composer.alpha = folded ? 0 : 1
            self.view.layoutIfNeeded()
        }
        let finish = { (_: Bool) in
            if self.composerDock == .tabAccessory, !self.composerOpen { self.composer.isHidden = true }
        }
        guard animated, view.window != nil, !Motion.reduced else {
            changes()
            finish(true)
            return
        }
        UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut], animations: changes, completion: finish)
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
        } else {
            newMessagesPill.setShown(false)
        }
        if snapshot.alerts > 0 { alertHighlight() }
    }

    /// Hands the rows to the list by id, the cheapest thing for the diffable data source to compare five times a second.
    /// Only messages that arrived since the last batch feed the mention index and the moderator check, and a message
    /// whose moderation changed is redrawn in place.
    private func applyRows(_ snapshot: ChatSnapshot) {
        var fresh = Self.rowsAdded(to: appliedRows, in: snapshot.rows)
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
            if let old = rowsByID[row.id], old.message.moderation != row.message.moderation { changed.append(row.id) }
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

    /// Opens a chatter's card for their name in a message, or from the message's actions.
    func presentUserCard(for user: ChatUser, message: ChatMessage?) {
        Haptics.selection()
        let isSelf = user.login.lowercased() == currentUserLogin?.lowercased()
        let card = ChatUserCardViewController(
            context: ChatUserCardViewController.Context(
                user: user,
                message: message,
                channelLogin: broadcasterLogin,
                canChat: !isAnonymous && !isReadOnly,
                canModerate: canModerate && user.login.lowercased() != broadcasterLogin?.lowercased(),
                isSelf: isSelf
            ),
            viewModel: viewModel
        )
        card.onMention = { [weak self] user in
            guard let self else { return }
            self.composer.insertMention(user.login)
            self.focusComposer()
        }
        card.onOpenProfile = { [weak self] user in
            guard let self else { return }
            self.delegate?.chatViewController(self, didTapUsername: user)
        }
        present(card, animated: true)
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

    @objc private func dismissKeyboardOnTap() {
        view.endEditing(true)
    }

    @objc private func handleMessageLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        let point = recognizer.location(in: collectionView)
        guard let indexPath = collectionView.indexPathForItem(at: point),
              let id = dataSource.itemIdentifier(for: indexPath), let row = rowsByID[id] else { return }
        Haptics.impact(.medium)
        let sourceRect = collectionView.layoutAttributesForItem(at: indexPath)
            .map { collectionView.convert($0.frame, to: view) }
            ?? CGRect(origin: view.convert(point, from: collectionView), size: .zero)
        presentMessageActions(for: row.message, sourceRect: sourceRect)
    }

}

extension ChatViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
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

    private func presentMessageActions(for message: ChatMessage, sourceRect: CGRect) {
        ChatMessageActions(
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
        ).present(from: self, sourceRect: sourceRect)
    }
}

extension ChatViewController: ChatInputViewDelegate {
    func chatInput(_ input: ChatInputView, didSubmit text: String) {
        Haptics.impact(.soft)
        input.beginSending(text)
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("/") {
            Task { [weak self] in
                guard let self else { return }
                let outcome = await self.viewModel.runCommand(text.trimmingCharacters(in: .whitespaces))
                if case .handled = outcome {
                    input.sendSucceeded(startsCooldown: false)
                    input.hideReply()
                } else {
                    self.performSend(text, input: input)
                }
            }
            return
        }
        performSend(text, input: input)
    }

    private func performSend(_ text: String, input: ChatInputView) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.viewModel.send(text)
                if result.isSent {
                    input.sendSucceeded()
                    if self.viewModel.currentReplyParentID == nil { input.hideReply() }
                } else {
                    Haptics.notify(.error)
                    input.sendFailed(result.dropReason ?? String(localized: "Message rejected"))
                }
            } catch {
                Haptics.notify(.error)
                input.sendFailed(Self.describe(error))
                MidgarLog.notice("Chat send failed: \(error)", category: .chat)
            }
            self.onComposerSummaryChanged?()
        }
    }

    private static func describe(_ error: Error) -> String {
        guard let apiError = error as? APIError else { return String(localized: "Failed to send") }
        switch apiError {
        case .unauthorized: return String(localized: "Sign in to chat")
        case .forbidden: return String(localized: "You can't send messages here")
        case .rateLimited: return String(localized: "Slow down — you're sending too fast")
        case .invalidRequest(let reason): return reason
        case .network: return String(localized: "Network error")
        case .timeout: return String(localized: "Timed out")
        default: return String(localized: "Failed to send")
        }
    }

    func chatInput(_ input: ChatInputView, suggestionsFor token: AutocompleteToken) -> [AutocompleteSuggestion] {
        switch token {
        case .emote(let query):
            return emoteSuggestions(matching: query)
        case .mention(let query):
            return mentionSuggestions(matching: query)
        }
    }

    func chatInputDidCancelReply(_ input: ChatInputView) {
        viewModel.setReply(parentID: nil)
        input.hideReply()
    }

    func beginReply(to message: ChatMessage) {
        guard !isAnonymous else { return }
        Haptics.impact(.light)
        viewModel.setReply(parentID: message.id)
        composer.showReply(displayName: message.author.displayName, text: message.plainText)
        DispatchQueue.main.async { [weak self] in
            self?.focusComposer()
        }
    }

    /// Every emote's lowercased name, shortest first, built once per catalog so a keystroke only scans it.
    private static func suggestionIndex(for catalog: EmoteCatalog) -> [(key: String, emote: Emote)] {
        var seen = Set<String>()
        return (Array(catalog.channel.values) + Array(catalog.global.values))
            .filter { seen.insert($0.name).inserted }
            .map { (key: $0.name.lowercased(), emote: $0) }
            .sorted { $0.key.count != $1.key.count ? $0.key.count < $1.key.count : $0.key < $1.key }
    }

    /// Names starting with the query first, then names containing it, shortest first, twenty at most.
    private func emoteSuggestions(matching query: String) -> [AutocompleteSuggestion] {
        let lowered = query.lowercased()
        var prefixed: [Emote] = []
        var containing: [Emote] = []
        for entry in emoteIndex where entry.key.contains(lowered) {
            if entry.key.hasPrefix(lowered) {
                prefixed.append(entry.emote)
                if prefixed.count == 20 { break }
            } else if containing.count < 20 {
                containing.append(entry.emote)
            }
        }
        return (prefixed + containing).prefix(20).map { .emote($0) }
    }

    private func mentionSuggestions(matching query: String) -> [AutocompleteSuggestion] {
        let lowered = query.lowercased()
        return chatterIndex
            .filter { $0.key.contains(lowered) }
            .sorted { $0.key < $1.key }
            .prefix(20)
            .map { .mention(login: $0.key, displayName: $0.value) }
    }
}
