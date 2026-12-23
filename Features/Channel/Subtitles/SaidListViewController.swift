import EmbrCore
import MidgarCore
import UIKit

/// What the streamer said, line by line. The list follows the picture, a tap on a line takes the picture and the chat
/// back to it, and everything heard so far can be searched. The page listens while it is open.
@MainActor
final class SaidListViewController: UIViewController {
    private enum Section {
        case lines
    }

    private enum Item: Hashable {
        /// What this is and where the words stay.
        case note
        case line(SpokenLine.ID)
        /// Why no more lines come for now, and what a tap does about it.
        case state
    }

    private let subtitles: SubtitleController
    private let searchController = UISearchController(searchResultsController: nil)
    private let jumpButton = UIButton(configuration: SaidListViewController.jumpConfiguration)
    private let headline = SaidListViewController.makeHeadline()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private lazy var liveItem = UIBarButtonItem(title: String(localized: "Live"), primaryAction: UIAction(title: String(localized: "Live")) { [weak self] _ in self?.goLive() })
    private var lines: [SpokenLine] = []
    /// What the last search went through, which is not done again while nothing in it changes.
    private var searched: (lines: [SpokenLine], query: String, wording: SubtitleController.Wording)?
    private var places: [SpokenLine.ID: Int] = [:]
    private var current: SpokenLine.ID?
    /// Where the times are told from, which can change once the stream's recording is found.
    private var start: Double?
    private var notice: PlayerPill.Content?
    private var isWaiting = true
    private var query = ""
    private var follows = true
    private var clock: Timer?

    private static let tick: TimeInterval = 0.25
    /// A line is gone back to with a moment to spare, so its first word is heard whole.
    private static let runUp = 0.4
    /// How far behind the picture the listening is while it still catches up.
    private static let catchingUp = 3.0

    init(subtitles: SubtitleController) {
        self.subtitles = subtitles
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        navigationItem.title = SubtitleCopy.whatWasSaid
        navigationItem.leftBarButtonItem = liveItem
        liveItem.isHidden = true
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = Theme.background
        bar.shadowColor = .clear
        navigationItem.standardAppearance = bar
        navigationItem.compactAppearance = bar
        navigationItem.scrollEdgeAppearance = bar
        if #available(iOS 27.0, *) { navigationItem.navigationBarMinimization.minimizationBehavior = .never }
        setUpSearch()
        setUpList()
        setUpJump()
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        subtitles.setListOpen(true)
        startClock()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("said", feature: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        clock?.invalidate()
        clock = nil
        subtitles.setListOpen(false)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        refresh()
        follow(animated: false)
    }

    private func setUpSearch() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.searchBar.placeholder = String(localized: "Search")
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = close
        if #available(iOS 26.0, *) {
            navigationItem.subtitle = SubtitleCopy.listHint
            navigationItem.preferredSearchBarPlacement = .integratedButton
            navigationItem.searchBarPlacementAllowsToolbarIntegration = false
            navigationItem.rightBarButtonItems = [close, navigationItem.searchBarPlacementBarButtonItem]
        }
        definesPresentationContext = true
    }

    private func setUpList() {
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.showsSeparators = false
        configuration.backgroundColor = .clear
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
            section.contentInsetsReference = .safeArea
            return section
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.keyboardDismissMode = .onDrag
        collectionView.contentInset = UIEdgeInsets(top: 4, left: 0, bottom: 12, right: 0)
        collectionView.delegate = self
        collectionView.accessibilityIdentifier = "said.list"
        view.addSubview(collectionView)
        setContentScrollView(collectionView)
        let line = UICollectionView.CellRegistration<SaidLineCell, SpokenLine.ID> { [weak self] cell, _, id in
            guard let self, let line = self.line(id) else { return }
            cell.configure(self.content(of: line), stand: self.stand(of: line), isReachable: self.isReachable(line))
        }
        let note = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, _ in
            cell.contentConfiguration = Self.note
            cell.backgroundConfiguration = .clear()
        }
        let state = UICollectionView.CellRegistration<SaidStateCell, Item> { [weak self] cell, _, _ in
            guard let self, let notice = self.notice else { return }
            let menu = self.subtitles.listening.status.value.asksForLanguage ? self.subtitles.spokenLanguageMenu : nil
            cell.configure(notice, menu: menu) { [weak self] in self?.subtitles.answer() }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { list, path, item in
            switch item {
            case .line(let id): list.dequeueConfiguredReusableCell(using: line, for: path, item: id)
            case .note: list.dequeueConfiguredReusableCell(using: note, for: path, item: item)
            case .state: list.dequeueConfiguredReusableCell(using: state, for: path, item: item)
            }
        }
    }

    private static var note: UIListContentConfiguration {
        var content = UIListContentConfiguration.cell()
        content.text = SubtitleCopy.listNote
        content.textProperties.font = .preferredFont(forTextStyle: .footnote)
        content.textProperties.color = Theme.secondaryText
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 10, trailing: 18)
        return content
    }

    private static var jumpConfiguration: UIButton.Configuration {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) { configuration = .glass() } else { configuration = .gray() }
        configuration.cornerStyle = .capsule
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium).applying(UIImage.SymbolConfiguration(weight: .semibold))
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        return configuration
    }

    /// The title for beside the way back to live, where the smallest iPhone has too little room for it in some languages:
    /// a title of the bar's own is cut there, and this one gets smaller. It stands in a view of its own because the bar
    /// takes that from a label it is given.
    private static func makeHeadline() -> UIView {
        let label = UILabel()
        label.text = SubtitleCopy.whatWasSaid
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.maximumContentSizeCategory = .extraExtraExtraLarge
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.textAlignment = .center
        label.accessibilityTraits.insert(.header)
        return UIStackView(arrangedSubviews: [label])
    }

    private func setUpJump() {
        jumpButton.isHidden = true
        jumpButton.accessibilityLabel = SubtitleCopy.listJump
        jumpButton.accessibilityIdentifier = "said.jump"
        jumpButton.translatesAutoresizingMaskIntoConstraints = false
        jumpButton.addAction(UIAction { [weak self] _ in self?.jump() }, for: .primaryActionTriggered)
        view.addSubview(jumpButton)
        NSLayoutConstraint.activate([
            jumpButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            jumpButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
    }

    private func startClock() {
        guard clock == nil else { return }
        let timer = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    /// The way back to live takes the place of the hint: whoever has gone back knows what a tap on a line does, and a phone
    /// has no room for both beside the search.
    private func showWayBack(_ isBehind: Bool) {
        guard liveItem.isHidden == isBehind else { return }
        liveItem.isHidden = !isBehind
        navigationItem.titleView = isBehind ? headline : nil
        if #available(iOS 26.0, *) { navigationItem.subtitle = isBehind ? nil : SubtitleCopy.listHint }
    }

    /// Four times a second: the lines heard since, the one the picture is at, and what is missing.
    private func refresh() {
        guard let page = subtitles.page else { return }
        let list = SaidList(of: subtitles.listening.listener.ledger, picture: page.pictureTime, until: page.source.isLive ? page.lastSeen ?? -.infinity : nil)
        let isReworded = searched.map { $0.wording != subtitles.wording } ?? false
        let shown = !isReworded && searched?.query == query && searched?.lines == list.lines ? lines : search(list)
        let notice = subtitles.notice
        let moves = list.current != current
        let isRetold = isReworded || subtitles.start != start
        let changes = shown != lines || notice != self.notice || isRetold
        current = list.current
        start = subtitles.start
        showWayBack(page.isBehind)
        let fillsGap = changes && !shown.starts(with: lines, by: { $0.id == $1.id })
        if changes {
            let change = { self.show(shown, notice: notice, isRetold: isRetold) }
            fillsGap || !follows ? keepingPlace(change) : change()
        }
        followStand()
        noteEmptiness(of: page)
        if moves || changes { follow(animated: !fillsGap) }
        showJump()
    }

    private func search(_ list: SaidList) -> [SpokenLine] {
        searched = (list.lines, query, subtitles.wording)
        return list.lines(with: query, in: subtitles.wording.language, text: subtitles.text(of:))
    }

    /// Lets lines come in or grow above what the viewer is reading without moving it.
    private func keepingPlace(_ change: () -> Void) {
        let first = follows ? nil : collectionView.indexPathsForVisibleItems.sorted().first { dataSource.itemIdentifier(for: $0) != .note }
        let anchor = first.flatMap { path in
            zip(dataSource.itemIdentifier(for: path), collectionView.layoutAttributesForItem(at: path)?.frame.minY)
        }
        UIView.performWithoutAnimation {
            change()
            guard let (item, place) = anchor, let path = dataSource.indexPath(for: item) else { return }
            collectionView.layoutIfNeeded()
            guard let now = collectionView.layoutAttributesForItem(at: path)?.frame.minY else { return }
            collectionView.contentOffset.y += now - place
        }
    }

    private func zip<A, B>(_ first: A?, _ second: B?) -> (A, B)? {
        guard let first, let second else { return nil }
        return (first, second)
    }

    private func show(_ shown: [SpokenLine], notice: PlayerPill.Content?, isRetold: Bool) {
        let known = places
        let changed = shown.filter { line in known[line.id].map { isRetold || lines[$0] != line } ?? false }.map { Item.line($0.id) }
        let isNewState = notice != self.notice
        let wasEmpty = lines.isEmpty
        lines = shown
        places = Dictionary(uniqueKeysWithValues: shown.enumerated().map { ($1.id, $0) })
        self.notice = notice
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.lines])
        if !shown.isEmpty, query.isEmpty { snapshot.appendItems([.note]) }
        snapshot.appendItems(shown.map { .line($0.id) })
        snapshot.reconfigureItems(changed)
        if !shown.isEmpty, query.isEmpty, notice != nil {
            snapshot.appendItems([.state])
            if isNewState, dataSource.indexPath(for: .state) != nil { snapshot.reconfigureItems([.state]) }
        }
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !wasEmpty && query.isEmpty && !Motion.reduced)
    }

    private func line(_ id: SpokenLine.ID) -> SpokenLine? { places[id].map { lines[$0] } }

    private func followStand() {
        for path in collectionView.indexPathsForVisibleItems {
            guard case .line(let id)? = dataSource.itemIdentifier(for: path), let line = line(id),
                  let cell = collectionView.cellForItem(at: path) as? SaidLineCell else { continue }
            cell.update(stand: stand(of: line), isReachable: isReachable(line))
        }
    }

    private func stand(of line: SpokenLine) -> SaidLineCell.Stand {
        if line.id == current { return .now }
        guard let picture = subtitles.page?.pictureTime else { return .said }
        return line.from > picture ? .ahead : .said
    }

    private func isReachable(_ line: SpokenLine) -> Bool {
        subtitles.page?.reaches(line.from) ?? false
    }

    private func content(of line: SpokenLine) -> SaidLineCell.Content {
        let isTranslated = subtitles.isTranslated(line)
        let written = isTranslated ? subtitles.wording.language.map(Locale.Language.init(identifier:)) : subtitles.listening.listener.languages?.spoken.language
        return SaidLineCell.Content(
            time: subtitles.time(of: line.from), spokenTime: subtitles.spokenTime(of: line.from), text: subtitles.text(of: line),
            original: isTranslated ? subtitles.spokenText(of: line) : nil, timeWidth: timeWidth,
            isRightToLeft: written?.characterDirection == .rightToLeft
        )
    }

    /// Room for the longest time the list shows, which on a stream is its newest.
    private var timeWidth: CGFloat {
        guard let last = lines.last else { return 0 }
        let widest = String(subtitles.time(of: last.from).map { $0.isNumber ? "0" : $0 })
        return (widest as NSString).size(withAttributes: [.font: SaidLineCell.timeFont]).width.rounded(.up)
    }

    /// Keeps the line the picture is at in sight: at the foot of the list while it is the newest, else in its middle.
    private func follow(animated: Bool) {
        guard follows, query.isEmpty, let current, let path = dataSource.indexPath(for: .line(current)), !UIAccessibility.isVoiceOverRunning || !animated else { return }
        let isNewest = current == lines.last?.id
        let target = isNewest ? IndexPath(item: collectionView.numberOfItems(inSection: 0) - 1, section: 0) : path
        collectionView.scrollToItem(at: target, at: isNewest ? .bottom : .centeredVertically, animated: animated && view.window != nil && !Motion.reduced)
    }

    private func jump() {
        Haptics.selection()
        follows = true
        follow(animated: true)
        showJump()
    }

    private func showJump() {
        let path = current.flatMap { dataSource.indexPath(for: .line($0)) }
        let isShown = !follows && query.isEmpty && path != nil
        if let path, let first = collectionView.indexPathsForVisibleItems.min() {
            jumpButton.configuration?.image = UIImage(systemName: path < first ? "arrow.up" : "arrow.down")
        }
        guard jumpButton.isHidden == isShown else { return }
        UIView.transition(with: jumpButton, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.jumpButton.isHidden = !isShown }
    }

    private func goLive() {
        Haptics.impact(.light)
        follows = true
        subtitles.page?.goLive()
    }

    private func noteEmptiness(of page: VideoViewController) {
        let listener = subtitles.listening.listener
        let isWaiting = listener.position.map { position in page.pictureTime.map { position < $0 - Self.catchingUp } ?? true } ?? true
        guard isWaiting != self.isWaiting || lines.isEmpty != (contentUnavailableConfiguration != nil) || lines.isEmpty else { return }
        self.isWaiting = isWaiting
        setNeedsUpdateContentUnavailableConfiguration()
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        contentUnavailableConfiguration = lines.isEmpty ? emptiness : nil
    }

    private var emptiness: UIContentUnavailableConfiguration {
        guard query.isEmpty else { return .search() }
        guard let notice else {
            guard isWaiting else { return Self.quiet }
            var waiting = UIContentUnavailableConfiguration.loading()
            waiting.text = SubtitleCopy.listWaiting
            return waiting
        }
        if let share = notice.progress {
            var loading = UIContentUnavailableConfiguration.loading()
            loading.text = notice.text
            loading.secondaryText = share.formatted(.percent.precision(.fractionLength(0)))
            return loading
        }
        var content = UIContentUnavailableConfiguration.empty()
        content.image = UIImage(systemName: notice.isAction ? "text.quote" : notice.symbol)
        content.text = notice.isAction ? SubtitleCopy.whatWasSaid : notice.text
        guard notice.isAction else { return content }
        let status = subtitles.listening.status.value, asksForData = status == .needsMobileData
        content.secondaryText = asksForData ? [SubtitleCopy.listAbout, SubtitleCopy.mobileDataCost].joined(separator: "\n") : SubtitleCopy.listAbout
        content.button = .borderedProminent()
        content.button.title = asksForData ? SubtitleCopy.mobileData : notice.text
        content.button.baseBackgroundColor = Theme.accent
        content.button.baseForegroundColor = Theme.onAccent
        content.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.subtitles.answer() }
        if status.asksForLanguage { content.buttonProperties.menu = subtitles.spokenLanguageMenu }
        if case .unsure = status {
            content.image = UIImage(systemName: notice.symbol)
            content.text = notice.text
            content.secondaryText = nil
            content.button.title = SubtitleCopy.chooseLanguage
        }
        if subtitles.offersAsSpoken {
            content.secondaryButton = .plain()
            content.secondaryButton.title = SubtitleCopy.asSpoken
            content.secondaryButtonProperties.primaryAction = UIAction { [weak self] _ in self?.subtitles.listAsSpoken() }
        }
        return content
    }

    private static var quiet: UIContentUnavailableConfiguration {
        var content = UIContentUnavailableConfiguration.empty()
        content.image = UIImage(systemName: "waveform")
        content.text = SubtitleCopy.listQuiet
        content.secondaryText = SubtitleCopy.listQuietHint
        return content
    }
}

extension SaidListViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .line(let id): line(id).map(isReachable) ?? false
        case .state, .note, nil: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if case .line(let id)? = dataSource.itemIdentifier(for: indexPath) { line(id).map(goBack) }
    }

    private func goBack(to line: SpokenLine) {
        guard isReachable(line) else { return }
        Haptics.impact(.light)
        follows = true
        subtitles.page?.go(to: line.from - Self.runUp)
        refresh()
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, case .line(let id)? = dataSource.itemIdentifier(for: path), let line = line(id) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self, weak collectionView] _ in
            guard let self else { return nil }
            let text = self.subtitles.text(of: line)
            let copy = UIAction(title: SubtitleCopy.copyLine, image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = text
                Haptics.selection()
            }
            let back = UIAction(title: SubtitleCopy.goBackHere, image: UIImage(systemName: "gobackward")) { [weak self] _ in self?.goBack(to: line) }
            let share = self.subtitles.pageToShare(line.from).map { ShareSheet.action($0, from: self, anchor: collectionView?.cellForItem(at: path)) }
            return UIMenu(children: [self.isReachable(line) ? back : nil, copy, share].compactMap { $0 })
        })
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        follows = false
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settleFollowing() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settleFollowing()
    }

    /// A list left where the line at the picture can be seen goes on following it.
    private func settleFollowing() {
        guard let current, let path = dataSource.indexPath(for: .line(current)) else { return }
        follows = collectionView.indexPathsForVisibleItems.contains(path)
        showJump()
    }
}

extension SaidListViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        guard text != query else { return }
        query = text
        refresh()
        if text.isEmpty { follow(animated: false) }
    }
}
