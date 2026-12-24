import UIKit
import Combine
import EmbrCore
import MidgarCore

/// Embr Studio's activity page: every follow, sub, gift, cheer, raid, redemption and donation the channel has had in
/// the last sixty days, told by stream. Each stream opens with its totals; each person's moments close together are
/// one story with what they wrote; follows that arrive together are one wave; support nobody has thanked yet carries a
/// Thank button that drafts the thank-you for chat, and the stream's heading thanks everyone at once. The regulars of
/// the month sit at the top, each a tap from everything they did. Founding Members of Embr carry their flame, color
/// and number, and the page wears the streamer's own look, or one they try on for this visit (D60).
final class ActivityViewController: UIViewController {
    private enum Item: Hashable {
        case overview
        case regulars
        case lookCard
        case moment(String)
        case empty(String)
    }

    private static let overviewSection = "overview"
    private static let lookCardClosedKey = "studio.activity.lookCardClosedAt"
    private static let lookCardRest: TimeInterval = 14 * 86_400

    private let store: ActivityStore
    private let session: StudioSession
    private let api: StudioAPI
    private let filterBar = ActivityFilterBar()
    private let search = UISearchController(searchResultsController: nil)
    private let pill = LookTastePill()
    private let emptyLabel = UILabel()
    private let loading = UIActivityIndicatorView(style: .medium)
    private var collection: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<String, Item>!
    private var sections: [ActivitySection] = []
    private var moments: [String: ActivityMoment] = [:]
    private var fingerprints: [Item: Int] = [:]
    private var overview: ActivitySection?
    private var regulars: [ActivityPerson] = []
    private var filter: ActivityFilter = .all
    private var query = ""
    private var look = ActivityLook.studio
    private var now = Date()
    private var renderPending = false
    private var rendered = false
    private var lookChanged = false
    private var clock: Timer?
    private var cancellables = Set<AnyCancellable>()
    private let defaults: UserDefaults

    init(store: ActivityStore, session: StudioSession, api: StudioAPI, defaults: UserDefaults = .standard) {
        self.store = store
        self.session = session
        self.api = api
        self.defaults = defaults
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = String(localized: "Activity", comment: "Studio activity page title")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: makeMenu())
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = String(localized: "Names, messages, rewards", comment: "Studio activity search placeholder")
        search.searchResultsUpdater = self
        navigationItem.searchController = search
        navigationItem.preferredSearchBarPlacement = .stacked
        navigationItem.hidesSearchBarWhenScrolling = true
        build()
        bind()
        applyLook()
        render()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("studio_activity", feature: true)
        LookTasteStore.shared.visitBegan(self)
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRender() }
        }
        Task { [weak self] in
            guard let self else { return }
            await self.store.load()
            if self.session.snapshot.features.contains(.followers) {
                await self.store.backfillFollowers(api: self.api)
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let leaving = isMovingFromParent || navigationController?.isBeingDismissed == true
        guard leaving else { return }
        clock?.invalidate()
        LookTasteStore.shared.visitEnded(self)
    }

    private func build() {
        collection = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.keyboardDismissMode = .onDrag
        collection.translatesAutoresizingMaskIntoConstraints = false
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.onSelect = { [weak self] filter in
            self?.filter = filter
            self?.render(scrollToTop: true)
        }
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = StudioPalette.muted
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        loading.color = StudioPalette.muted
        loading.translatesAutoresizingMaskIntoConstraints = false
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.onKeep = { [weak self] in self?.openFittingRoom() }
        let views: [UIView] = [collection, filterBar, emptyLabel, loading, pill]
        views.forEach(view.addSubview)
        NSLayoutConstraint.activate([
            filterBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            filterBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collection.topAnchor.constraint(equalTo: filterBar.bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.messageRoom(under: filterBar.bottomAnchor).centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor, constant: -24),
            loading.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 12),
            loading.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            pill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pill.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
        makeDataSource()
    }

    /// A stretch's heading stays in view while its moments pass under it, unless large letters make it so tall that it would
    /// keep a third of a phone's page.
    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
            configuration.backgroundColor = .clear
            configuration.showsSeparators = false
            let isOverview = self?.dataSource?.sectionIdentifier(for: index) == Self.overviewSection
            configuration.headerMode = isOverview ? .none : .supplementary
            configuration.headerTopPadding = 0
            configuration.leadingSwipeActionsConfigurationProvider = { [weak self] path in self?.leadingSwipe(at: path) }
            configuration.trailingSwipeActionsConfigurationProvider = { [weak self] path in self?.trailingSwipe(at: path) }
            let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
            let width = environment.container.effectiveContentSize.width
            let inset = max((width - 760) / 2, 0)
            section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: inset, bottom: isOverview ? 0 : 8, trailing: inset)
            if environment.traitCollection.stacksRows { section.boundarySupplementaryItems.forEach { $0.pinToVisibleBounds = false } }
            return section
        }
    }

    private func makeDataSource() {
        let momentCell = UICollectionView.CellRegistration<ActivityMomentCell, String> { [weak self] cell, _, id in
            guard let self, let moment = self.moments[id] else { return }
            cell.show(moment, member: ActivityMembers.look(for: moment.userID, isSample: self.store.isSample), look: self.look, now: self.now)
            cell.onThank = { [weak self] in self?.thank(moment.entries.filter(\.needsThanks)) }
        }
        let overviewCell = UICollectionView.CellRegistration<ActivityOverviewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.show(self.overview, toThank: self.store.toThank, look: self.look, now: self.now)
            cell.onToThank = { [weak self] in
                guard let self else { return }
                self.filter = .toThank
                self.render(scrollToTop: true)
            }
        }
        let regularsCell = UICollectionView.CellRegistration<ActivityRegularsCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.show(self.regulars, isSample: self.store.isSample, look: self.look)
            cell.onSelect = { [weak self] id in self?.openPerson(id) }
        }
        let lookCell = UICollectionView.CellRegistration<ActivityLookCardCell, Item> { [weak self] cell, _, _ in
            cell.onTry = { [weak self] in self?.openFittingRoom() }
            cell.onClose = { [weak self] in self?.closeLookCard() }
        }
        let emptyCell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, _, _ in
            var content = UIListContentConfiguration.cell()
            content.text = String(localized: "Nothing yet this stream. Follows, subs, gifts and raids land here the moment they happen.", comment: "Studio activity, the live stream with no activity yet")
            content.textProperties.color = StudioPalette.muted
            content.textProperties.font = .preferredFont(forTextStyle: .subheadline)
            cell.contentConfiguration = content
            var background = UIBackgroundConfiguration.listCell()
            background.backgroundColor = .clear
            cell.backgroundConfiguration = background
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collection) { collection, path, item in
            switch item {
            case .overview: collection.dequeueConfiguredReusableCell(using: overviewCell, for: path, item: item)
            case .regulars: collection.dequeueConfiguredReusableCell(using: regularsCell, for: path, item: item)
            case .lookCard: collection.dequeueConfiguredReusableCell(using: lookCell, for: path, item: item)
            case .moment(let id): collection.dequeueConfiguredReusableCell(using: momentCell, for: path, item: id)
            case .empty(let id): collection.dequeueConfiguredReusableCell(using: emptyCell, for: path, item: id)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<ActivitySectionHeaderView>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, path in
            guard let self, let id = self.dataSource.sectionIdentifier(for: path.section), let section = self.sections.first(where: { $0.id == id }) else { return }
            view.show(section, look: self.look, now: self.now)
            view.onThankAll = { [weak self] in self?.thank(section.unthanked) }
        }
        dataSource.supplementaryViewProvider = { collection, _, path in
            collection.dequeueConfiguredReusableSupplementary(using: header, for: path)
        }
    }

    private func bind() {
        store.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.scheduleRender() }
            .store(in: &cancellables)
        LookTasteStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                if self.view.window != nil { LookTasteStore.shared.visitBegan(self) }
                self.applyLook()
            }
            .store(in: &cancellables)
        SupporterStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyLook() }
            .store(in: &cancellables)
    }

    private func applyLook() {
        let next = ActivityLook.current()
        guard next != look || !rendered else { return }
        look = next
        UIView.animate(withDuration: rendered && !UIAccessibility.isReduceMotionEnabled ? 0.35 : 0) {
            self.view.backgroundColor = next.background
            self.navigationController?.navigationBar.tintColor = next.accent
        }
        lookChanged = true
        render()
    }

    /// Gathers a burst of changes, such as a gift bomb's or a page of follows, into one redraw.
    private func scheduleRender() {
        guard !renderPending else { return }
        renderPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.renderPending = false
            self.render()
        }
    }

    private func render(scrollToTop: Bool = false) {
        now = Date()
        let everything = ActivityTimeline.build(entries: store.entries, streams: store.streams, now: now)
        sections = filter == .all && query.isEmpty
            ? everything
            : ActivityTimeline.build(entries: store.entries, streams: store.streams, filter: filter, query: query, now: now)
        overview = everything.first { section in
            switch section.kind {
            case .live, .stream: true
            case .offStream: false
            }
        }
        regulars = ActivityTimeline.regulars(entries: store.entries, streams: store.streams, since: now.addingTimeInterval(-30 * 86_400))
        moments = Dictionary(sections.flatMap(\.moments).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        filterBar.show(selected: filter, toThank: store.toThank, look: look)
        var snapshot = NSDiffableDataSourceSnapshot<String, Item>()
        if filter == .all, query.isEmpty, store.isLoaded {
            snapshot.appendSections([Self.overviewSection])
            var items: [Item] = [.overview]
            if !regulars.isEmpty { items.append(.regulars) }
            if showsLookCard { items.append(.lookCard) }
            snapshot.appendItems(items, toSection: Self.overviewSection)
        }
        for section in sections {
            snapshot.appendSections([section.id])
            let items: [Item] = section.moments.isEmpty ? [.empty(section.id)] : section.moments.map { .moment($0.id) }
            snapshot.appendItems(items, toSection: section.id)
        }
        var changed: [Item] = []
        var next: [Item: Int] = [:]
        for item in snapshot.itemIdentifiers {
            let print = fingerprint(item)
            next[item] = print
            if let old = fingerprints[item], old != print { changed.append(item) }
        }
        fingerprints = next
        let shown = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(lookChanged ? snapshot.itemIdentifiers.filter(shown.contains) : changed.filter(shown.contains))
        lookChanged = false
        let animate = rendered && !UIAccessibility.isReduceMotionEnabled
        dataSource.apply(snapshot, animatingDifferences: animate)
        refreshVisibleHeaders()
        rendered = true
        if scrollToTop, !snapshot.itemIdentifiers.isEmpty {
            collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
        }
        loading.isHidden = !(store.isBackfilling || !store.isLoaded)
        if loading.isHidden { loading.stopAnimating() } else { loading.startAnimating() }
        emptyLabel.isHidden = !(sections.isEmpty && store.isLoaded)
        emptyLabel.text = emptyText
    }

    /// Headers carry totals and the Thank All count, which change without their section's identity changing.
    private func refreshVisibleHeaders() {
        for path in collection.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard let header = collection.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path) as? ActivitySectionHeaderView,
                  let id = dataSource.sectionIdentifier(for: path.section),
                  let section = sections.first(where: { $0.id == id }) else { continue }
            header.show(section, look: look, now: now)
            header.onThankAll = { [weak self] in self?.thank(section.unthanked) }
        }
    }

    private var emptyText: String {
        if !query.isEmpty { return String(localized: "Nothing matches “\(query)”.", comment: "Studio activity, no search results") }
        switch filter {
        case .all: return String(localized: "Your follows, subs, gifts, bits and raids gather here, stream by stream.", comment: "Studio activity, empty page")
        case .toThank: return String(localized: "Everyone's been thanked. 💜", comment: "Studio activity, nobody left to thank")
        default: return String(localized: "None of these in the last 60 days.", comment: "Studio activity, a filter with nothing in it")
        }
    }

    private func fingerprint(_ item: Item) -> Int {
        var hasher = Hasher()
        switch item {
        case .overview:
            hasher.combine(overview?.totals.follows)
            hasher.combine(overview?.totals.subs)
            hasher.combine(overview?.totals.gifted)
            hasher.combine(overview?.totals.bits)
            hasher.combine(overview?.totals.raiders)
            hasher.combine(overview?.id)
            hasher.combine(store.toThank)
            hasher.combine(Int(now.timeIntervalSince1970 / 60))
        case .regulars:
            hasher.combine(regulars.map(\.userID))
            hasher.combine(regulars.map(\.weight))
        case .moment(let id):
            hasher.combine(moments[id]?.entries.map(\.id))
            hasher.combine(moments[id]?.entries.map(\.thanked))
        case .lookCard, .empty:
            break
        }
        return hasher.finalize()
    }

    private var showsLookCard: Bool {
        guard case .available = LookTasteStore.shared.state else { return false }
        guard let closed = defaults.object(forKey: Self.lookCardClosedKey) as? Date else { return true }
        return Date().timeIntervalSince(closed) > Self.lookCardRest
    }

    private func closeLookCard() {
        defaults.set(Date(), forKey: Self.lookCardClosedKey)
        Haptics.selection()
        render()
    }

    private func makeMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.menuItems() ?? [])
        }])
    }

    private func menuItems() -> [UIMenuElement] {
        var items: [UIMenuElement] = []
        let unthanked = store.entries.filter(\.needsThanks)
        if !unthanked.isEmpty {
            items.append(UIAction(title: String(localized: "Mark Everything Thanked", comment: "Studio activity menu"), image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in
                self?.store.setThanked(unthanked.map(\.id), true)
                Haptics.notify(.success)
            })
        }
        let member = SupporterStore.shared.isSupporter
        items.append(UIAction(
            title: member ? String(localized: "Your Look", comment: "Studio activity menu, a Founding Member's looks") : String(localized: "Try a Founding Member Look", comment: "Studio activity menu"),
            image: UIImage(systemName: "flame")
        ) { [weak self] _ in self?.openFittingRoom() })
        return items
    }

    private func openFittingRoom() {
        let sheet = SupporterViewController.sheet(placement: .feature, tasteSurface: .activity)
        present(sheet, animated: true)
    }

    private func openPerson(_ userID: String) {
        guard store.person(userID) != nil else { return }
        let page = ActivityPersonViewController(userID: userID, store: store, session: session)
        page.onThank = { [weak self] entries in self?.thank(entries) }
        navigationController?.pushViewController(page, animated: true)
    }

    /// Drafts a thank-you for chat from what the people gave; the streamer can change it before it goes, or only mark
    /// it thanked when they said it out loud.
    func thank(_ entries: [ActivityEntry]) {
        guard !entries.isEmpty else { return }
        let ids = entries.map(\.id)
        let alert = UIAlertController(
            title: entries.count == 1 || Set(entries.map(\.userName)).count == 1
                ? String(localized: "Thank in Chat", comment: "Studio activity, the thank-you sheet's title")
                : String(localized: "Thank \(Set(entries.map(\.userName)).count) People", comment: "Studio activity, the thank-you sheet's title for several people"),
            message: String(localized: "Goes to your chat as you. Change it first if you like.", comment: "Studio activity, the thank-you sheet"),
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.text = ActivityFormat.thanks(for: entries)
            field.autocapitalizationType = .sentences
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: String(localized: "Send", comment: "Studio activity, sends the thank-you"), style: .default) { [weak self, weak alert] _ in
            let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            self?.send(text, thanking: ids)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Thanked Out Loud", comment: "Studio activity, marks it thanked without sending"), style: .default) { [weak self] _ in
            self?.store.setThanked(ids, true)
            Haptics.notify(.success)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.preferredAction = alert.actions.first
        let host: UIViewController = navigationController ?? self
        (host.presentedViewController ?? host).present(alert, animated: true)
    }

    private func send(_ text: String, thanking ids: [String]) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.session.chat.send(text)
                guard result.isSent else {
                    self.toast(String(localized: "Twitch held the message back. Try again in a moment.", comment: "Studio activity toast"))
                    return
                }
                self.store.setThanked(ids, true)
                Haptics.notify(.success)
                self.toast(String(localized: "Thanked in chat", comment: "Studio activity toast"))
            } catch {
                MidgarLog.notice("Activity thank-you failed: \(error)", category: .studio)
                self.toast(String(localized: "That didn't send. Try again in a moment.", comment: "Studio activity toast"))
            }
        }
    }

    /// Shows on the navigation's view, so it is seen from a person's page too.
    private func toast(_ text: String) {
        StudioToast.show(text, in: navigationController?.view ?? view)
    }

    private func leadingSwipe(at path: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .moment(let id)? = dataSource.itemIdentifier(for: path), let moment = moments[id], moment.needsThanks else { return nil }
        let action = UIContextualAction(style: .normal, title: String(localized: "Thank", comment: "Studio activity swipe")) { [weak self] _, _, done in
            self?.thank(moment.entries.filter(\.needsThanks))
            done(true)
        }
        action.image = UIImage(systemName: "text.bubble.fill")
        action.backgroundColor = look.accent
        return UISwipeActionsConfiguration(actions: [action])
    }

    private func trailingSwipe(at path: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .moment(let id)? = dataSource.itemIdentifier(for: path), let moment = moments[id], moment.isSupport else { return nil }
        let support = moment.entries.filter(\.isSupport).map(\.id)
        let needs = moment.needsThanks
        let action = UIContextualAction(style: .normal, title: needs
            ? String(localized: "Thanked", comment: "Studio activity swipe, marks it thanked")
            : String(localized: "Not Thanked", comment: "Studio activity swipe, puts it back to thank")
        ) { [weak self] _, _, done in
            self?.store.setThanked(support, needs)
            Haptics.selection()
            done(true)
        }
        action.image = UIImage(systemName: needs ? "checkmark.circle.fill" : "arrow.uturn.backward.circle")
        action.backgroundColor = needs ? StudioPalette.good.withAlphaComponent(0.85) : StudioPalette.raised
        return UISwipeActionsConfiguration(actions: [action])
    }

    #if DEBUG
    /// Poses the page for screenshots: a filter, a person's page or the thank-you sheet.
    func poseForScreenshot(_ pose: String) {
        switch pose {
        case "thank":
            if let moment = sections.flatMap(\.moments).first(where: \.needsThanks) { thank(moment.entries.filter(\.needsThanks)) }
        case "person":
            if let id = regulars.first?.userID { openPerson(id) }
        case "wear":
            LookTasteStore.shared.poseForScreenshots(spent: false)
            LookTasteStore.shared.choose(SupporterLookChoice(theme: .dusk, accent: .rose, chatFont: .rounded, badgeColor: .rose, nameStyle: .glow, icon: nil))
        case "tothank":
            filter = .toThank
            render(scrollToTop: true)
        default:
            break
        }
    }
    #endif
}

extension ActivityViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard case .moment(let id)? = dataSource.itemIdentifier(for: indexPath) else { return false }
        return moments[id]?.userID != nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .moment(let id)? = dataSource.itemIdentifier(for: indexPath), let userID = moments[id]?.userID else { return }
        openPerson(userID)
    }
}

extension ActivityViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        guard text != query else { return }
        query = text
        render()
    }
}

/// A short line at the foot of a Studio page that says what just happened.
enum StudioToast {
    @MainActor
    static func show(_ text: String, in view: UIView) {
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
            toast.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -70),
            toast.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
            toast.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
        ])
        UIAccessibility.post(notification: .announcement, argument: text)
        toast.alpha = 0
        UIView.animate(withDuration: 0.2) { toast.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: 2.5, options: [], animations: { toast.alpha = 0 }, completion: { _ in toast.removeFromSuperview() })
    }
}
