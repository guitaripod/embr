import UIKit
import Combine
import EmbrCore
import MidgarCore

/// The Chats tab: chats kept open without their video, in a strip across the top with unread and highlight counts.
/// The phone shows the chat in front; a wide iPad shows up to three side by side, the ones picked most recently. The
/// strip starts with Mentions, everything that stood out for the viewer in any open chat. Each chat can wear a style
/// of its own (`ChatStyleStore`), opened from the brush in the bar, its column header or its chip.
@MainActor
final class ChatsViewController: UIViewController {
    private enum StripItem: Hashable {
        case mentions
        case chat(String)
    }

    private let model: ChatsModel
    private let auth: AuthService
    private let styles: ChatStyleStore
    private lazy var styleItem = UIBarButtonItem(
        image: UIImage(systemName: "paintbrush.pointed"),
        primaryAction: UIAction(title: String(localized: "Style Chat")) { [weak self] _ in self?.styleSelectedChat() }
    )
    private var drewEyeToStyle = false
    private var strip: UICollectionView!
    private var stripHeight: NSLayoutConstraint!
    private var columnsUnderStrip: NSLayoutConstraint!
    private var columnsAtTop: NSLayoutConstraint!
    private var keyboardFrame: CGRect?
    private var makesRoom = false
    private var stripSource: UICollectionViewDiffableDataSource<Int, StripItem>!
    private var chipStates: [StripItem: ChipState] = [:]
    private let columns = UIStackView()
    private let emptyState = UIStackView()
    private var controllers: [String: ChatViewController] = [:]
    private lazy var composerAccessoryView: ChatComposerAccessoryView = {
        let accessory = ChatComposerAccessoryView()
        accessory.onCompose = { [weak self] emotes in
            self?.syncFloatingComposer()
            self?.frontChat?.focusComposer(emotes: emotes)
        }
        accessory.onLayout = { [weak self] in self?.syncFloatingComposer() }
        return accessory
    }()
    private var composerAccessory: AnyObject?
    private var isOnScreen = false
    private var controllerSessions: [String: ChatsModel.Session] = [:]
    private var columnViews: [String: ChatColumnView] = [:]
    private var recent: [String] = []
    private var shown: [String] = []
    private var renderScheduled = false
    private var cancellables = Set<AnyCancellable>()
    private var liveIDs: Set<String> = []
    private var avatars: [String: URL] = [:]
    private var presenceTask: Task<Void, Never>?

    init(model: ChatsModel = .shared, auth: AuthService = .shared, styles: ChatStyleStore = .shared) {
        self.model = model
        self.auth = auth
        self.styles = styles
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Chats")
        tabBarItem = UITabBarItem(
            title: String(localized: "Chats"),
            image: UIImage(systemName: "bubble.left.and.bubble.right"),
            selectedImage: UIImage(systemName: "bubble.left.and.bubble.right.fill")
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(
                image: UIImage(systemName: "plus"),
                primaryAction: UIAction(title: String(localized: "Add a Chat")) { [weak self] _ in self?.presentPicker() }
            ),
            styleItem,
        ]
        keepTitleWhole()
        setUpStrip()
        setUpColumns()
        setUpEmptyState()
        model.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.scheduleRender() }
            .store(in: &cancellables)
        styles.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] channelID in self?.applyStyles(only: channelID) }
            .store(in: &cancellables)
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: ChatsViewController, _) in
            controller.render()
        }
        Task { [weak self] in
            await self?.model.activate()
            self?.render()
        }
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isOnScreen = true
        updateComposerAccessory(animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("chats", feature: true)
        model.setVisible(Set(shown))
        startPresence()
        drawEyeToStyleOnce()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isOnScreen = false
        updateComposerAccessory(animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model.setVisible([])
        presenceTask?.cancel()
        presenceTask = nil
        styles.endVisit()
    }

    /// Reads which open chats are live, and each channel's picture once, while the page is on screen: every minute,
    /// one request for the streams and one for any pictures still missing.
    private func startPresence() {
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.readPresence()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func readPresence() async {
        let ids = model.entries.map(\.id)
        guard !ids.isEmpty else { return }
        let api = AppContainer.shared.api
        let missing = ids.filter { avatars[$0] == nil }
        async let streams = try? api.streams(userIDs: Array(ids.prefix(100)))
        async let users = missing.isEmpty ? [] : ((try? await api.users(ids: Array(missing.prefix(100)))) ?? [])
        let live = await streams
        let pictures = await users
        guard !Task.isCancelled else { return }
        if let live { liveIDs = Set(live.map(\.userID)) }
        for user in pictures { avatars[user.id] = user.profileImageURL }
        scheduleRender()
    }

    /// On a phone-shaped window with a bar across the bottom, the chat in front writes from the tab bar itself: its
    /// composer folds into the tab bar's accessory, in the same glass, and opens above the keyboard when tapped. A
    /// vertical bar's accessory floats over the fold and the chat columns, so there the composer stays in each column.
    private var foldsComposerIntoTabBar: Bool {
        guard #available(iOS 26.0, *) else { return false }
        guard tabBarController != nil, !VerticalBar.isPresent(in: traitCollection) else { return false }
        return !OrientationCoordinator.usesTabletLayout(for: view.bounds.size)
    }

    private var frontChat: ChatViewController? {
        shown.first.flatMap { controllers[$0] }
    }

    /// Shows the folded composer while this tab is on screen with a chat open, and takes it away otherwise, since
    /// the accessory belongs to the whole tab bar.
    private func updateComposerAccessory(animated: Bool) {
        guard #available(iOS 26.0, *), let tabBarController else { return }
        let wanted = foldsComposerIntoTabBar && isOnScreen && frontChat != nil
        if wanted {
            refreshComposerAccessory()
            if composerAccessory == nil || tabBarController.bottomAccessory !== composerAccessory {
                let accessory = UITabAccessory(contentView: composerAccessoryView)
                composerAccessory = accessory
                tabBarController.setBottomAccessory(accessory, animated: animated)
            }
        } else if let accessory = composerAccessory {
            composerAccessory = nil
            if tabBarController.bottomAccessory === accessory {
                tabBarController.setBottomAccessory(nil, animated: animated)
            }
        }
    }

    /// Hands the folded composer's frame to the chat in front, so its open composer floats in the same place and
    /// shape. The chats stand deeper than the page and take the phone's new width later, so they are laid out first.
    /// Where the folded composer does not lie inside the chat, because it spans two of them, the open one keeps a small
    /// distance to the chat's edges.
    private func syncFloatingComposer() {
        guard let chat = frontChat, chat.isViewLoaded, composerAccessoryView.window != nil else { return }
        columns.layoutIfNeeded()
        let frame = composerAccessoryView.convert(composerAccessoryView.bounds, to: chat.view)
        guard frame.width > 0, frame.height > 0 else { return }
        let sides = min(frame.minX, chat.view.bounds.width - frame.maxX)
        chat.setFloatingComposerGeometry(horizontalInset: sides > 0 ? sides : ChatMetrics.footComposerInset, height: frame.height)
    }

    /// On a phone held sideways the strip, the chats' headers and the keyboard left no room for the message field, let
    /// alone for a line of chat, so both step aside while a chat is written in. Only the keyboard's latest frame counts:
    /// halfway through a turn UIKit also tells of one that is far too tall, and a keyboard pulled down slowly is told of
    /// once the finger lets go.
    private func makeRoomToWrite() {
        let isWriting = shown.contains { controllers[$0]?.isComposing == true }
        let makes = isWriting && roomOverKeyboard.map { $0 < roomToKeepStrip } ?? false
        guard makes != makesRoom else { return }
        makesRoom = makes
        columnsUnderStrip.isActive = false
        columnsAtTop.isActive = false
        (makes ? columnsAtTop : columnsUnderStrip).isActive = true
        strip.alpha = makes ? 0 : 1
        showHeaders()
        view.layoutIfNeeded()
    }

    /// The page's height between its bar and the keyboard, or nil while no keyboard stands at the page's foot. It comes
    /// from the keyboard's notices, because this page must not own a keyboard guide: UIKit lays out every view that owns
    /// one as another of them enters the window, as each chat does for its message field, and so laid out the page halfway
    /// through taking a chat in, with its column still without a place, and never came to rest.
    private var roomOverKeyboard: CGFloat? {
        guard let keyboardFrame, let screen = view.window?.windowScene?.screen else { return nil }
        let keyboard = view.convert(keyboardFrame, from: screen.coordinateSpace)
        guard keyboard.minY < view.bounds.maxY, keyboard.maxY >= view.bounds.maxY else { return nil }
        return keyboard.minY - view.safeAreaInsets.top
    }

    /// The strip and the headers leave and come back inside the keyboard's own movement.
    @objc private func keyboardWillMove(_ notification: Notification) {
        guard let info = notification.userInfo,
              let frame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return } // duo-audit:ignore decides whether the strip of chats steps aside; each chat's composer follows keyboardLayoutGuide
        keyboardFrame = frame
        let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let curve = info[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 7
        let options: UIView.AnimationOptions = [UIView.AnimationOptions(rawValue: curve << 16), .beginFromCurrentState, .allowUserInteraction]
        UIView.animate(withDuration: duration, delay: 0, options: options) { self.makeRoomToWrite() }
    }

    /// What the strip, the headers, the message field and three lines of chat need between the page's bar and the
    /// keyboard.
    private var roomToKeepStrip: CGFloat {
        let headers = shown.count > 1 ? ChatColumnView.headerRoom : 0
        return stripHeight.constant + headers + UIFontMetrics(forTextStyle: .body).scaledValue(for: 130)
    }

    private func showHeaders() {
        columnViews.values.forEach { $0.setShowsHeader(shown.count > 1 && !makesRoom) }
    }

    private func refreshComposerAccessory() {
        guard let chat = frontChat else { return }
        composerAccessoryView.show(placeholder: chat.composerPlaceholder, draft: chat.composerDraft, canCompose: chat.canCompose)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyFoldToColumns()
        let fits = columnCapacity
        if fits != lastCapacity {
            lastCapacity = fits
            render()
        }
        updateComposerAccessory(animated: false)
        makeRoomToWrite()
        syncFloatingComposer()
    }

    private var lastCapacity = 1

    /// Divides the open chats on the fold: the chat on the leading page ends where the crease
    /// begins and the next starts after it, so no message is written across the hinge.
    private var columnWidthConstraints: [NSLayoutConstraint] = []
    private var appliedFold: FoldRegion?

    private func applyFoldToColumns() {
        let folded = isViewLoaded ? Fold.region(in: view) : nil
        let vertical: FoldRegion?
        if case .vertical? = folded { vertical = folded } else { vertical = nil }
        guard vertical != appliedFold || columnWidthConstraints.isEmpty else { return }
        appliedFold = vertical
        NSLayoutConstraint.deactivate(columnWidthConstraints)
        let chats = columns.arrangedSubviews
        guard let first = chats.first, chats.count > 0 else {
            columnWidthConstraints = []
            return
        }
        var constraints: [NSLayoutConstraint] = []
        if let vertical, case .vertical(let minX, let maxX) = vertical, chats.count > 1 {
            let insets = view.safeAreaInsets
            let leadingWidth = minX - insets.left
            let trailingWidth = view.bounds.width - insets.right - maxX
            if leadingWidth >= 220, trailingWidth >= 220 {
                constraints.append(first.widthAnchor.constraint(equalToConstant: leadingWidth))
                let reference = chats[1]
                for chat in chats.dropFirst() {
                    constraints.append(chat.widthAnchor.constraint(equalTo: reference.widthAnchor))
                }
                columnWidthConstraints = constraints
                columns.spacing = maxX - minX
                NSLayoutConstraint.activate(constraints)
                return
            }
        }
        columns.spacing = 1
        for chat in chats.dropFirst() {
            constraints.append(chat.widthAnchor.constraint(equalTo: first.widthAnchor))
        }
        columnWidthConstraints = constraints
        NSLayoutConstraint.activate(constraints)
    }

    /// How many chats fit side by side: one on a phone, two in a sideways phone window (where two
    /// conversations are the whole screen and one column would run 700-point lines), and up to three
    /// at about 330 points each on a tablet.
    private var columnCapacity: Int {
        if OrientationCoordinator.isSideways(traitCollection) {
            return max(1, min(2, Int(view.bounds.width / 360)))
        }
        guard traitCollection.horizontalSizeClass == .regular else { return 1 }
        return max(1, min(3, Int(view.bounds.width / 330)))
    }

    private func setUpStrip() {
        let layout = UICollectionViewCompositionalLayout { _, _ in
            let size = NSCollectionLayoutSize(widthDimension: .estimated(120), heightDimension: .absolute(Self.chipHeight))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 8
            section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: ChatMetrics.edge, bottom: 6, trailing: ChatMetrics.edge)
            return section
        }
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.scrollDirection = .horizontal
        layout.configuration = configuration
        strip = UICollectionView(frame: .zero, collectionViewLayout: layout)
        strip.backgroundColor = .clear
        strip.showsHorizontalScrollIndicator = false
        strip.delegate = self
        strip.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(strip)

        let chip = UICollectionView.CellRegistration<ChatChipCell, StripItem> { [weak self] cell, _, item in
            guard let self else { return }
            let state = self.chipState(for: item)
            cell.show(state.title, symbol: state.symbol, avatar: state.avatar, live: state.live, count: state.count, alert: state.alert, selected: state.selected, tint: state.tint)
        }
        stripSource = UICollectionViewDiffableDataSource(collectionView: strip) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: chip, for: indexPath, item: item)
        }
    }

    /// Chips grow with Dynamic Type, and the strip with them.
    nonisolated private static var chipHeight: CGFloat {
        UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 36)
    }

    private func setUpColumns() {
        stripHeight = strip.heightAnchor.constraint(equalToConstant: Self.chipHeight + 12)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: ChatsViewController, _) in
            controller.stripHeight.constant = Self.chipHeight + 12
            controller.strip.collectionViewLayout.invalidateLayout()
        }
        columns.axis = .horizontal
        columns.distribution = .fill
        columns.spacing = 1
        columns.backgroundColor = Theme.surface
        columns.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(columns)
        columnsUnderStrip = columns.topAnchor.constraint(equalTo: strip.bottomAnchor)
        columnsAtTop = columns.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            strip.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stripHeight,
            columnsUnderStrip,
            columns.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            columns.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillMove(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil) // duo-audit:ignore decides whether the strip of chats steps aside; each chat's composer follows keyboardLayoutGuide
    }

    private func setUpEmptyState() {
        let symbol = UIImageView(image: UIImage(systemName: "bubble.left.and.bubble.right"))
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .regular)
        symbol.tintColor = Theme.secondaryText
        let title = UILabel()
        title.text = String(localized: "Keep chats open")
        title.font = .preferredFont(forTextStyle: .title3)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = Theme.primaryText
        let body = UILabel()
        body.text = String(localized: "Chats stay connected here without the video, with what you missed counted on each, each in a style of your own. On iPad, three fit side by side.")
        body.font = .preferredFont(forTextStyle: .subheadline)
        body.adjustsFontForContentSizeCategory = true
        body.textColor = Theme.secondaryText
        body.textAlignment = .center
        body.numberOfLines = 0
        var configuration = UIButton.Configuration.filled()
        configuration.title = String(localized: "Add a Chat")
        configuration.image = UIImage(systemName: "plus")
        configuration.imagePadding = 6
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = Theme.accent
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.presentPicker() })
        [symbol, title, body, button].forEach(emptyState.addArrangedSubview)
        emptyState.axis = .vertical
        emptyState.alignment = .center
        emptyState.spacing = 12
        emptyState.setCustomSpacing(20, after: body)
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyState)
        NSLayoutConstraint.activate([
            emptyState.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            emptyState.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor, constant: 16),
            emptyState.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor, constant: -16),
        ])
    }

    /// One render per turn of the main queue: several chats talking at once publish a batch every 200 ms each, and each
    /// batch only changes the chip counts the last render already asked for.
    private func scheduleRender() {
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            self.render()
        }
    }

    /// Lays the screen out for the open chats: the strip, then the chat in front, or on a wide iPad as many as fit side
    /// by side in strip order, the most recently picked first to stay.
    private func render() {
        dropReplacedControllers()
        let ids = model.entries.map(\.id)
        recent.removeAll { !ids.contains($0) }
        if let selected = model.selected?.id {
            recent.removeAll { $0 == selected }
            recent.insert(selected, at: 0)
        }
        let capacity = columnCapacity
        var picked = Set(recent.prefix(capacity))
        for id in ids where picked.count < capacity { picked.insert(id) }
        let next = ids.filter { picked.contains($0) }
        if next != shown || shown.contains(where: { columnViews[$0] == nil }) {
            shown = next
            layoutColumns()
        }
        showHeaders()
        for (id, column) in columnViews {
            column.setTitle(model.entries.first { $0.id == id }?.name ?? id)
            column.setWorn(styles.wornTemplate(in: id))
        }
        if case .wearing(let worn, _) = styles.taste, !ids.contains(worn) { styles.endVisit(closing: worn) }
        styleItem.isHidden = ids.isEmpty
        updateComposerAccessory(animated: true)
        setHidden(emptyState, !ids.isEmpty)
        setHidden(columns, ids.isEmpty)
        setHidden(strip, ids.isEmpty && model.mentions.isEmpty)
        if view.window != nil { model.setVisible(Set(shown)) }
        updateStrip(items: [.mentions] + ids.map(StripItem.chat))
    }

    /// What one chip shows; the strip redraws a chip only when this changes.
    private struct ChipState: Equatable {
        let title: String
        let symbol: String?
        let count: Int
        let alert: Bool
        let selected: Bool
        var avatar: URL?
        var live = false
        var tint: UIColor?

        /// What decides the chip's width: a count that only changes value or color is redrawn in place, without asking
        /// the strip to measure its chips again.
        var widthKey: String {
            "\(title)|\(symbol ?? "")|\(avatar != nil)|\(ChatChipCell.badgeText(count)?.count ?? 0)"
        }
    }

    private func chipState(for item: StripItem) -> ChipState {
        switch item {
        case .mentions:
            let unseen = model.unseenMentions
            return ChipState(title: String(localized: "Mentions"), symbol: "at", count: unseen, alert: unseen > 0, selected: false)
        case .chat(let id):
            let session = model.session(for: id)
            return ChipState(
                title: model.entries.first { $0.id == id }?.name ?? id,
                symbol: nil,
                count: session?.unread ?? 0,
                alert: (session?.highlights ?? 0) > 0,
                selected: shown.contains(id),
                avatar: avatars[id],
                live: liveIDs.contains(id),
                tint: styles.style(for: id)?.accent?.uiColor
            )
        }
    }

    /// Busy chats change the model several times a second; the strip is applied again only when its chips or their
    /// order changed, and then only the chips that look different are redrawn.
    private func updateStrip(items: [StripItem]) {
        let states = Dictionary(uniqueKeysWithValues: items.map { ($0, chipState(for: $0)) })
        let current = stripSource.snapshot()
        let changed = items.filter { chipStates[$0] != nil && chipStates[$0] != states[$0] }
        defer { chipStates = states }
        if current.itemIdentifiers == items {
            let resized = changed.filter { chipStates[$0]?.widthKey != states[$0]?.widthKey }
            for item in changed where !resized.contains(item) {
                guard let state = states[item], let indexPath = stripSource.indexPath(for: item),
                      let cell = strip.cellForItem(at: indexPath) as? ChatChipCell else { continue }
                cell.show(state.title, symbol: state.symbol, avatar: state.avatar, live: state.live, count: state.count, alert: state.alert, selected: state.selected, tint: state.tint)
            }
            guard !resized.isEmpty else { return }
            var snapshot = current
            snapshot.reconfigureItems(resized)
            stripSource.apply(snapshot, animatingDifferences: false)
            return
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, StripItem>()
        snapshot.appendSections([0])
        snapshot.appendItems(items, toSection: 0)
        snapshot.reconfigureItems(changed.filter { current.indexOfItem($0) != nil })
        stripSource.apply(snapshot, animatingDifferences: false)
    }

    private func setHidden(_ view: UIView, _ hidden: Bool) {
        if view.isHidden != hidden { view.isHidden = hidden }
    }

    /// Takes down the chat of every column whose session the model replaced, as it does when the viewer signs in or
    /// out, so the column is built again around the new one.
    private func dropReplacedControllers() {
        for (id, session) in controllerSessions where model.session(for: id) !== session {
            controllerSessions[id] = nil
            columnViews.removeValue(forKey: id)?.removeFromSuperview()
            guard let controller = controllers.removeValue(forKey: id) else { continue }
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
    }

    private func layoutColumns() {
        for id in Array(columnViews.keys) where !shown.contains(id) {
            columnViews.removeValue(forKey: id)?.removeFromSuperview()
            if let controller = controllers[id] {
                controller.willMove(toParent: nil)
                controller.view.removeFromSuperview()
                controller.removeFromParent()
            }
        }
        for id in Array(controllers.keys) where !model.contains(id) {
            controllers.removeValue(forKey: id)
            controllerSessions.removeValue(forKey: id)
        }
        for (index, id) in shown.enumerated() {
            guard let session = model.session(for: id) else { continue }
            let column = columnViews[id] ?? makeColumn(for: session)
            if column.superview !== columns {
                columns.insertArrangedSubview(column, at: min(index, columns.arrangedSubviews.count))
            } else if columns.arrangedSubviews.firstIndex(of: column) != index {
                columns.removeArrangedSubview(column)
                columns.insertArrangedSubview(column, at: min(index, columns.arrangedSubviews.count))
            }
        }
    }

    private func makeColumn(for session: ChatsModel.Session) -> ChatColumnView {
        let id = session.entry.id
        let controller = controllers[id] ?? {
            let chat = ChatViewController(
                viewModel: session.viewModel,
                isAnonymous: session.viewer == nil,
                currentUserLogin: session.viewer?.login,
                broadcasterLogin: session.entry.login
            )
            chat.delegate = self
            let entry = session.entry
            chat.pageToShare = { _ in .channel(id: entry.id, login: entry.login, name: entry.name) }
            if foldsComposerIntoTabBar {
                chat.setComposerDock(.tabAccessory)
                chat.onComposerSummaryChanged = { [weak self, weak chat] in
                    guard let self, let chat, chat === self.frontChat else { return }
                    self.refreshComposerAccessory()
                }
            }
            controllers[id] = chat
            controllerSessions[id] = session
            return chat
        }()
        let column = ChatColumnView()
        column.onClose = { [weak self] in self?.model.close(id) }
        column.onWatch = { [weak self] in self?.watch(session.entry) }
        column.onStyle = { [weak self] in self?.presentStyle(for: session.entry) }
        controller.applyStyle(styles.style(for: id))
        addChild(controller)
        column.embed(controller.view)
        controller.didMove(toParent: self)
        columnViews[id] = column
        return column
    }

    #if DEBUG
    /// Opens the picker or Mentions over the tab, for a screenshot.
    func presentForScreenshot(_ sheet: String) {
        switch sheet {
        case "mentions": presentMentions()
        case "style": styleSelectedChat()
        case "compose": frontChat?.focusComposer()
        case "emotes": frontChat?.focusComposer(emotes: true)
        case "typing", "multiline", "reply", "auto", "emotetap", "sendtap":
            frontChat?.focusComposer()
            let drafts = [
                "typing": "gg that was clean",
                "multiline": "that last fight was unreal, the timing on the parry and then the swap into the shield build right before the boss phase change",
                "auto": "that was so cozy",
                "sendtap": "see you all tomorrow",
            ]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let chat = self?.frontChat else { return }
                chat.composeForScreenshot(draft: drafts[sheet], reply: sheet == "reply")
                guard sheet == "emotetap" || sheet == "sendtap" else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    let tapped = chat.tapComposerForTesting(sheet == "sendtap" ? "send" : "emote")
                    MidgarLog.info("chats: composer \(sheet) reached its button: \(tapped)", category: .chat)
                }
            }
        case "tap":
            let tapped = composerAccessoryView.tapFieldForTesting()
            MidgarLog.info("chats: folded composer tap reached the field: \(tapped)", category: .chat)
        case "draft":
            frontChat?.focusComposer()
            frontChat?.composeForScreenshot(draft: "see you all at the finals tonight", reply: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.frontChat?.endComposing() }
        default: presentPicker()
        }
    }
    #endif

    private func presentPicker() {
        let picker = ChatPickerViewController { [weak self] entry in
            self?.model.open(entry)
        }
        let navigation = UINavigationController(rootViewController: picker)
        SheetShape.prepare(navigation, from: self)
        present(navigation, animated: true)
    }

    /// Opens the style sheet of the chat in front, or the one picked last when several share the screen.
    private func styleSelectedChat() {
        guard let entry = model.selected else { return }
        presentStyle(for: entry)
    }

    /// Opens a chat's style sheet over it, with its newest messages to draw the style on.
    func presentStyle(for entry: ChatsModel.Entry) {
        guard presentedViewController == nil else { return }
        Haptics.selection()
        if !shown.contains(entry.id) { model.select(entry.id) }
        let rows: [ChatRow] = controllers[entry.id]?.appliedRows ?? []
        let messages: [ChatMessage] = rows.suffix(12).map(\.message).filter(Self.drawsInPreview)
        let catalog = model.session(for: entry.id)?.viewModel.catalog ?? EmoteCatalog()
        present(ChatStyleViewController.sheet(for: entry, messages: messages, catalog: catalog, from: self), animated: true)
    }

    /// Whether a message stands for the chat in its style's preview: a visible chatter's line, not a channel notice.
    private static func drawsInPreview(_ message: ChatMessage) -> Bool {
        message.moderation == .visible && message.notice == nil && !message.fragments.isEmpty
    }

    /// Dresses every chat on screen in its style again, or only the one that changed.
    private func applyStyles(only channelID: String?) {
        for (id, controller) in controllers where channelID == nil || channelID == id {
            controller.applyStyle(styles.style(for: id))
        }
        scheduleRender()
    }

    /// The first time chats are open and no style sheet has been, the brush bounces once, so it is found without a
    /// word or a prompt.
    private func drawEyeToStyleOnce() {
        guard !drewEyeToStyle, !model.entries.isEmpty, !UserDefaults.standard.bool(forKey: ChatStyleViewController.openedKey),
              !UIAccessibility.isReduceMotionEnabled else { return }
        drewEyeToStyle = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.styleItem.addSymbolEffect(.bounce, options: .repeat(2))
        }
    }

    private func presentMentions() {
        model.markMentionsSeen()
        let mentions = MentionsViewController(model: model) { [weak self] mention in
            self?.model.select(mention.channel.id)
        }
        let navigation = UINavigationController(rootViewController: mentions)
        SheetShape.prepare(navigation, from: self)
        present(navigation, animated: true)
    }

    /// Tapping the chip of the chat already showing alone offers what its column header offers when chats share the
    /// screen: watching the stream or closing the chat.
    private func presentChatActions(for entry: ChatsModel.Entry, from source: UIView?) {
        let sheet = UIAlertController(title: entry.name, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Style Chat"), style: .default) { [weak self] _ in
            self?.presentStyle(for: entry)
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Watch Stream"), style: .default) { [weak self] _ in
            self?.watch(entry)
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Close Chat"), style: .destructive) { [weak self] _ in
            Haptics.impact(.light)
            self?.model.close(entry.id)
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = sheet.popoverPresentationController, let source {
            popover.sourceView = source
            popover.sourceRect = source.bounds
        }
        present(sheet, animated: true)
    }

    private func watch(_ entry: ChatsModel.Entry) {
        guard let url = URL(string: "embr://channel/\(entry.login)"), let tabBar = tabBarController as? RootTabBarController else { return }
        let router = DeepLinkRouter()
        Task { await router.handle(url, from: tabBar) }
    }
}

extension ChatsViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        Haptics.selection()
        switch stripSource.itemIdentifier(for: indexPath) {
        case .mentions: presentMentions()
        case .chat(let id):
            if shown.count == 1, shown.first == id, let entry = model.entries.first(where: { $0.id == id }) {
                presentChatActions(for: entry, from: collectionView.cellForItem(at: indexPath))
            } else {
                model.select(id)
            }
        case nil: break
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, case .chat(let id) = stripSource.itemIdentifier(for: indexPath),
              let index = model.entries.firstIndex(where: { $0.id == id }) else { return nil }
        let entry = model.entries[index]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIMenuElement] = [
                UIAction(title: String(localized: "Style Chat"), image: UIImage(systemName: "paintbrush.pointed")) { _ in self?.presentStyle(for: entry) },
                UIAction(title: String(localized: "Watch Stream"), image: UIImage(systemName: "play.rectangle")) { _ in self?.watch(entry) },
            ]
            var order: [UIAction] = []
            if index > 0 {
                order.append(UIAction(title: String(localized: "Move Left"), image: UIImage(systemName: "arrow.left")) { _ in self?.model.move(from: index, to: index - 1) })
            }
            if let count = self?.model.entries.count, index < count - 1 {
                order.append(UIAction(title: String(localized: "Move Right"), image: UIImage(systemName: "arrow.right")) { _ in self?.model.move(from: index, to: index + 1) })
            }
            if !order.isEmpty { actions.append(UIMenu(options: .displayInline, children: order)) }
            actions.append(UIAction(title: String(localized: "Close Chat"), image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in self?.model.close(id) })
            return UIMenu(title: entry.name, children: actions)
        }
    }
}

extension ChatsViewController: ChatViewControllerDelegate {
    /// While the chat in front writes above the keyboard, the folded copy in the tab bar steps aside, so a hardware
    /// keyboard, which leaves the tab bar on screen, never shows two composers.
    func chatViewController(_ controller: ChatViewController, isComposing: Bool) {
        guard controller === frontChat else { return }
        composerAccessoryView.isUserInteractionEnabled = !isComposing
        UIView.animate(withDuration: 0.2) {
            self.composerAccessoryView.alpha = isComposing ? 0 : 1
        }
    }

    func chatViewController(_ controller: ChatViewController, didTapUsername user: ChatUser) {
        let profile = ProfileSheetViewController(login: user.login, navigator: navigationController)
        SheetShape.prepare(profile, from: self)
        present(profile, animated: true)
    }

    func chatViewController(_ controller: ChatViewController, didTapEmote emote: Emote) {}

    func chatViewController(_ controller: ChatViewController, didTapLink url: URL) {
        openWebLink(url)
    }

    func chatViewController(_ controller: ChatViewController, didRequestReplyTo message: ChatMessage) {
        controller.beginReply(to: message)
    }

    func chatViewControllerDidRequestLogin(_ controller: ChatViewController) {
        guard let anchor = view.window else { return }
        Task { [weak self] in
            do {
                _ = try await self?.auth.login(presentationAnchor: anchor)
            } catch {
                MidgarLog.notice("chats login failed: \(error)", category: .auth)
            }
        }
    }
}
