import UIKit
import EmbrCore
import MidgarCore

@MainActor
final class ChannelVideosViewController: UIViewController {
    private enum Item: Hashable {
        case vod(VideoOnDemand)
        case clip(Clip)
        case schedule(ScheduleSegment)
    }

    private let broadcasterID: String
    private let api: TwitchAPIProviding
    private let section: Section

    private let segmented = UISegmentedControl(words: [String(localized: "Videos"), String(localized: "Clips"), String(localized: "Schedule")])
    private lazy var titleBar = FoldTitleBar(content: segmented)
    private let widthWatch = LayoutWidthWatch()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var keyboardFocus: ListKeyboardFocus?
    private let spinner = UIActivityIndicatorView(style: .large)
    private let emptyView = EmptyStateView(symbol: "film.stack", message: String(localized: "Nothing here yet."))

    private var vods: [VideoOnDemand] = []
    private var clips: [Clip] = []
    private var schedule: [ScheduleSegment] = []
    private var vodCursor: String?
    private var clipCursor: String?
    private var vodHasMore = true
    private var clipHasMore = true
    private var scheduleLoaded = false
    private var scheduleFailed = false
    private var loadingVods = false
    private var loadingClips = false
    private var loadingSchedule = false

    private var showingClips: Bool { segmented.selectedSegmentIndex == 1 }
    private var showingSchedule: Bool { segmented.selectedSegmentIndex == 2 }

    /// The page opens on the section the viewer asked for: the chat's long-press menu names all three.
    enum Section: Int {
        case videos = 0
        case clips = 1
        case schedule = 2
    }

    init(
        broadcasterID: String,
        channelName: String,
        section: Section = .videos,
        api: TwitchAPIProviding = TwitchAPIClient.shared
    ) {
        self.broadcasterID = broadcasterID
        self.section = section
        self.api = api
        super.init(nibName: nil, bundle: nil)
        title = channelName
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        segmented.selectedSegmentIndex = section.rawValue
        segmented.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        navigationItem.titleView = titleBar
        setUpCollectionView()
        keyboardFocus = ListKeyboardFocus(collectionView: collectionView)
        setUpDataSource()
        setUpStates()
        load()
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: ChannelVideosViewController, _) in
            controller.collectionView.collectionViewLayout.invalidateLayout()
            var snapshot = controller.dataSource.snapshot()
            guard !snapshot.sectionIdentifiers.isEmpty else { return }
            snapshot.reloadSections(snapshot.sectionIdentifiers)
            controller.dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + ListKeyboardFocus.keyCommands(action: #selector(keyboardFocusCommand(_:)))
    }

    @objc private func keyboardFocusCommand(_ command: UIKeyCommand) {
        keyboardFocus?.handle(command)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard navigationController?.topViewController === self, presentedViewController == nil else { return }
        if !isFirstResponder { becomeFirstResponder() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshVideoDetails()
    }

    /// Redraws the videos' lines, which say what is left of one the viewer started and which are kept to watch later.
    private func refreshVideoDetails() {
        guard dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        let videos = snapshot.itemIdentifiers.filter { if case .vod = $0 { true } else { false } }
        guard !videos.isEmpty else { return }
        snapshot.reconfigureItems(videos)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isFirstResponder { resignFirstResponder() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        titleBar.update(in: view)
        collectionView.takePageMargins()
        widthWatch.invalidateIfNeeded(collectionView)
    }

    #if DEBUG
    func selectSegmentForScreenshot(_ index: Int) {
        guard isViewLoaded, index < segmented.numberOfSegments else { return }
        segmented.selectedSegmentIndex = index
        segmentChanged()
    }
    #endif

    @objc private func segmentChanged() {
        Haptics.selection()
        keyboardFocus?.clear()
        collectionView.collectionViewLayout.invalidateLayout()
        if needsLoad { load() } else { render() }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    private var needsLoad: Bool {
        if showingSchedule { return !scheduleLoaded && !loadingSchedule }
        if showingClips { return clips.isEmpty && !loadingClips }
        return vods.isEmpty && !loadingVods
    }

    private var usesGrid: Bool { StreamListLayout.usesCards(traitCollection) }

    /// A plain list on the phone; on iPad, videos and clips become a card grid and the schedule
    /// sits in columns.
    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] _, environment in
            MainActor.assumeIsolated {
                guard StreamListLayout.usesCards(environment.traitCollection) else {
                    var config = UICollectionLayoutListConfiguration(appearance: .plain)
                    config.backgroundColor = .clear
                    config.showsSeparators = false
                    return NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
                }
                if self?.showingSchedule == true {
                    let section = StreamListLayout.channelRowsSection(
                        environment: environment, estimatedHeight: 80, fold: StreamListLayout.foldGrid(in: self?.collectionView))
                    section.contentInsets.top = 12
                    section.contentInsets.bottom = 24
                    return section
                }
                return StreamListLayout.cardSection(environment: environment, fold: StreamListLayout.foldGrid(in: self?.collectionView))
            }
        }
    }

    private func setUpCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        Fold.invalidateLayout(of: collectionView)
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func setUpDataSource() {
        let vodReg = UICollectionView.CellRegistration<MediaRowCell, VideoOnDemand> { cell, _, vod in
            cell.configure(
                thumbnail: MediaRowCell.thumbnailURL(vod.thumbnailURLTemplate),
                title: vod.title,
                meta: Self.meta(of: vod),
                duration: MediaRowCell.duration(Double(vod.durationSeconds))
            )
        }
        let clipReg = UICollectionView.CellRegistration<MediaRowCell, Clip> { cell, _, clip in
            cell.configure(
                thumbnail: clip.thumbnailURL,
                title: clip.title,
                meta: [String(localized: "clipped by \(clip.creatorName)"), MediaRowCell.views(clip.viewCount)].dotted,
                duration: MediaRowCell.duration(clip.duration)
            )
        }
        let vodCardReg = UICollectionView.CellRegistration<MediaCardCell, VideoOnDemand> { cell, _, vod in
            cell.configure(
                thumbnail: MediaRowCell.thumbnailURL(vod.thumbnailURLTemplate, width: 640, height: 360),
                title: vod.title,
                meta: Self.meta(of: vod),
                duration: MediaRowCell.duration(Double(vod.durationSeconds))
            )
        }
        let clipCardReg = UICollectionView.CellRegistration<MediaCardCell, Clip> { cell, _, clip in
            cell.configure(
                thumbnail: clip.thumbnailURL,
                title: clip.title,
                meta: [String(localized: "clipped by \(clip.creatorName)"), MediaRowCell.views(clip.viewCount)].dotted,
                duration: MediaRowCell.duration(clip.duration)
            )
        }
        let scheduleReg = UICollectionView.CellRegistration<ScheduleRowCell, ScheduleSegment> { [weak self] cell, _, segment in
            cell.alignsWithMargins = self?.usesGrid ?? false
            cell.configure(with: segment)
        }
        dataSource = UICollectionViewDiffableDataSource<Int, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            let grid = self?.usesGrid ?? false
            switch item {
            case .vod(let vod):
                if grid { return collectionView.dequeueConfiguredReusableCell(using: vodCardReg, for: indexPath, item: vod) }
                return collectionView.dequeueConfiguredReusableCell(using: vodReg, for: indexPath, item: vod)
            case .clip(let clip):
                if grid { return collectionView.dequeueConfiguredReusableCell(using: clipCardReg, for: indexPath, item: clip) }
                return collectionView.dequeueConfiguredReusableCell(using: clipReg, for: indexPath, item: clip)
            case .schedule(let segment):
                return collectionView.dequeueConfiguredReusableCell(using: scheduleReg, for: indexPath, item: segment)
            }
        }
    }

    /// When the video came out and how often it was watched, or, for one the viewer left part way through, what is
    /// left of it.
    private static func meta(of vod: VideoOnDemand) -> String {
        let library = LibraryStore.shared
        if let entry = library.progress[vod.id], VideoResume.isInProgress(position: entry.position, duration: TimeInterval(vod.durationSeconds)) {
            let left = LibraryActions.remaining(VideoResume.remaining(position: entry.position, duration: TimeInterval(vod.durationSeconds)))
            return [MediaRowCell.relative(vod.publishedAt), left].dotted
        }
        let kept = library.isSaved(videoID: vod.id) ? [LibraryActions.watchLaterTitle(kept: false)] : []
        return ([MediaRowCell.relative(vod.publishedAt), MediaRowCell.views(vod.viewCount)] + kept).dotted
    }

    private func setUpStates() {
        for v in [spinner, emptyView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
            NSLayoutConstraint.activate([
                v.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                v.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                v.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
                v.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
            ])
        }
        emptyView.isHidden = true
        spinner.hidesWhenStopped = true
    }

    private func render() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        let items: [Item]
        let empty: Bool
        let loadingNow: Bool
        let message: String
        if showingSchedule {
            items = schedule.map(Item.schedule)
            empty = schedule.isEmpty
            loadingNow = loadingSchedule
            message = scheduleFailed ? String(localized: "Couldn't load the schedule.") : String(localized: "No upcoming streams scheduled.")
        } else if showingClips {
            items = clips.map(Item.clip)
            empty = clips.isEmpty
            loadingNow = loadingClips
            message = String(localized: "No clips yet.")
        } else {
            items = vods.map(Item.vod)
            empty = vods.isEmpty
            loadingNow = loadingVods
            message = String(localized: "No past broadcasts available.")
        }
        snapshot.appendItems(items, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: true)
        keyboardFocus?.refresh()
        emptyView.setMessage(message)
        emptyView.onRetry = (showingSchedule && scheduleFailed) ? { [weak self] in self?.load() } : nil
        if loadingNow && empty { spinner.startAnimating() } else { spinner.stopAnimating() }
        emptyView.isHidden = !empty || loadingNow
    }

    private func load() {
        if showingSchedule { loadSchedule(); return }
        let clipsMode = showingClips
        if clipsMode {
            guard !loadingClips, clipHasMore else { return }
            loadingClips = true
        } else {
            guard !loadingVods, vodHasMore else { return }
            loadingVods = true
        }
        render()
        Task { [weak self] in
            guard let self else { return }
            do {
                if clipsMode {
                    let page = try await self.api.clips(broadcasterID: self.broadcasterID, after: self.clipCursor, first: 20)
                    self.clipCursor = page.cursor
                    self.clipHasMore = page.cursor != nil
                    let known = Set(self.clips.map(\.id))
                    self.clips.append(contentsOf: HiddenClips().visible(page.items).filter { !known.contains($0.id) })
                } else {
                    let page = try await self.api.videos(userID: self.broadcasterID, after: self.vodCursor, first: 20)
                    self.vodCursor = page.cursor
                    self.vodHasMore = page.cursor != nil
                    let known = Set(self.vods.map(\.id))
                    self.vods.append(contentsOf: page.items.filter { !known.contains($0.id) })
                }
            } catch {
                MidgarLog.notice("media load \(self.broadcasterID) failed: \(error)", category: .api)
            }
            if clipsMode { self.loadingClips = false } else { self.loadingVods = false }
            self.render()
        }
    }

    private func loadSchedule() {
        guard !loadingSchedule, !scheduleLoaded else { return }
        loadingSchedule = true
        scheduleFailed = false
        render()
        Task { [weak self] in
            guard let self else { return }
            do {
                let segments = try await TwitchAPIClient.shared.schedule(broadcasterID: self.broadcasterID)
                self.schedule = segments.filter { $0.canceledUntil == nil }
                self.scheduleLoaded = true
                MidgarLog.info("schedule \(self.broadcasterID): \(self.schedule.count) segments", category: .api)
            } catch APIError.notFound {
                self.schedule = []
                self.scheduleLoaded = true
                MidgarLog.info("schedule \(self.broadcasterID): none published", category: .api)
            } catch {
                self.schedule = []
                self.scheduleFailed = true
                MidgarLog.failure(.network, .unknown, "schedule \(self.broadcasterID) failed: \(error)", category: .api)
            }
            self.loadingSchedule = false
            self.render()
        }
    }
}

extension ChannelVideosViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        Haptics.selection()
        switch item {
        case .vod(let vod):
            navigationController?.pushViewController(VODViewController(vod: vod), animated: true)
        case .clip(let clip):
            playClip(clip)
        case .schedule:
            break
        }
    }

    /// A clip saves to the Library and a video keeps to watch later from its menu, beside its link.
    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let source = collectionView.cellForItem(at: indexPath)
        switch item {
        case .clip(let clip):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                let page = SharePage.clip(clip)
                let links = [ShareSheet.action(page, from: self, anchor: source), ShareSheet.copyAction(page)]
                return UIMenu(children: [
                    LibraryActions.saveAction(clip),
                    UIMenu(options: .displayInline, children: links),
                ])
            }
        case .vod(let vod):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                let page = SharePage.video(vod)
                let links = [ShareSheet.action(page, from: self, anchor: source), ShareSheet.copyAction(page)]
                return UIMenu(children: [
                    LibraryActions.watchLaterAction(vod) { [weak self] in self?.refreshVideoDetails() },
                    UIMenu(options: .displayInline, children: links),
                ])
            }
        case .schedule:
            return nil
        }
    }

    #if DEBUG
    func playFirstClipForScreenshot() {
        guard let clip = clips.first else { return }
        playClip(clip)
    }
    #endif

    private func playClip(_ clip: Clip) {
        guard let index = clips.firstIndex(of: clip) else { return }
        let pager = ClipPager(api: api, broadcasterID: broadcasterID, cursor: clipCursor, hasMore: clipHasMore)
        present(ClipFeedViewController(clips: clips, startIndex: index, pager: pager), animated: true)
    }
}

extension ChannelVideosViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard !showingSchedule else { return }
        guard let max = indexPaths.map(\.item).max() else { return }
        if max >= dataSource.snapshot().numberOfItems - 4 { load() }
    }
}

@MainActor
final class MediaRowCell: MarginedListCell {
    private let thumbnail = UIImageView()
    private let durationBadge = PaddedBadge()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let images = AppContainer.shared.images
    private var imageTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (row: MediaRowCell, _) in row.fitLines() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateConfiguration(using state: UICellConfigurationState) {
        var background = UIBackgroundConfiguration.listCell().updated(for: state)
        background.backgroundColor = .clear
        backgroundConfiguration = background
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            PressFeedback.apply(isHighlighted, to: contentView, scale: 0.98, dimming: 0.8)
        }
    }

    /// Large letters get the lines they need for when and by whom, which two hold otherwise.
    private func fitLines() {
        metaLabel.numberOfLines = traitCollection.stacksRows ? 0 : 2
    }

    func configure(thumbnail url: URL?, title: String, meta: String, duration: String) {
        fitLines()
        titleLabel.text = title
        metaLabel.text = meta
        durationBadge.text = duration
        durationBadge.isHidden = duration.isEmpty
        thumbnail.image = nil
        imageTask?.cancel()
        guard let url else { return }
        if let cached = images.cachedImage(for: url) { thumbnail.image = cached; return }
        let scale = traitCollection.displayScale
        imageTask = Task { [weak self] in
            let image = await self?.images.image(for: url, targetScale: scale)
            guard !Task.isCancelled else { return }
            self?.thumbnail.reveal(image)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        thumbnail.image = nil
        PressFeedback.reset(contentView)
    }

    private func setUp() {
        thumbnail.contentMode = .scaleAspectFill
        thumbnail.clipsToBounds = true
        thumbnail.backgroundColor = Theme.surface
        thumbnail.layer.cornerRadius = 8
        thumbnail.layer.cornerCurve = .continuous
        thumbnail.translatesAutoresizingMaskIntoConstraints = false

        durationBadge.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 22)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.primaryText
        titleLabel.numberOfLines = 2

        metaLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .regular), maximumPointSize: 18)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = Theme.secondaryText

        let text = UIStackView(arrangedSubviews: [titleLabel, metaLabel])
        text.axis = .vertical
        text.spacing = 4
        text.alignment = .leading
        text.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(thumbnail)
        thumbnail.addSubview(durationBadge)
        contentView.addSubview(text)

        let asTallAsPicture = thumbnail.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8)
        asTallAsPicture.priority = .defaultLow
        NSLayoutConstraint.activate([
            asTallAsPicture,
            thumbnail.leadingAnchor.constraint(equalTo: sides.leadingAnchor),
            thumbnail.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 8),
            thumbnail.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            text.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 8),
            thumbnail.widthAnchor.constraint(equalToConstant: 142),
            thumbnail.heightAnchor.constraint(equalTo: thumbnail.widthAnchor, multiplier: 9.0 / 16.0),
            durationBadge.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: -4),
            durationBadge.bottomAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: -4),
            text.leadingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: 12),
            text.trailingAnchor.constraint(equalTo: sides.trailingAnchor),
            text.centerYAnchor.constraint(equalTo: thumbnail.centerYAnchor)
        ])
    }

    nonisolated static func thumbnailURL(_ template: String, width: Int = 320, height: Int = 180) -> URL? {
        guard !template.isEmpty else { return nil }
        return URL(string: template
            .replacingOccurrences(of: "%{width}", with: String(width))
            .replacingOccurrences(of: "%{height}", with: String(height)))
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func views(_ count: Int) -> String {
        Counted.views(count)
    }

    static func relative(_ date: Date) -> String {
        TimeAgo.counted(date)
    }
}

/// A video or clip as a card for the iPad grid: the thumbnail across the full width, title
/// and details beneath it.
@MainActor
private final class MediaCardCell: UICollectionViewCell {
    private let thumbnail = UIImageView()
    private let durationBadge = PaddedBadge()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let images = AppContainer.shared.images
    private var imageTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            PressFeedback.apply(isHighlighted, to: contentView)
        }
    }

    func configure(thumbnail url: URL?, title: String, meta: String, duration: String) {
        titleLabel.text = title
        metaLabel.text = meta
        durationBadge.text = duration
        durationBadge.isHidden = duration.isEmpty
        thumbnail.image = nil
        imageTask?.cancel()
        guard let url else { return }
        if let cached = images.cachedImage(for: url) { thumbnail.image = cached; return }
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 2
        imageTask = Task { [weak self] in
            let image = await self?.images.image(for: url, targetScale: scale)
            guard !Task.isCancelled else { return }
            self?.thumbnail.reveal(image)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        thumbnail.image = nil
        PressFeedback.reset(contentView)
    }

    private func setUp() {
        hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: 14))

        thumbnail.contentMode = .scaleAspectFill
        thumbnail.clipsToBounds = true
        thumbnail.backgroundColor = Theme.surface
        thumbnail.layer.cornerRadius = 12
        thumbnail.layer.cornerCurve = .continuous
        thumbnail.translatesAutoresizingMaskIntoConstraints = false

        durationBadge.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.primaryText
        titleLabel.numberOfLines = 2

        metaLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .regular))
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = Theme.secondaryText

        let text = UIStackView(arrangedSubviews: [titleLabel, metaLabel])
        text.axis = .vertical
        text.spacing = 3
        text.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(thumbnail)
        thumbnail.addSubview(durationBadge)
        contentView.addSubview(text)

        NSLayoutConstraint.activate([
            thumbnail.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            thumbnail.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            thumbnail.heightAnchor.constraint(equalTo: thumbnail.widthAnchor, multiplier: 9.0 / 16.0),
            durationBadge.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: -8),
            durationBadge.bottomAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: -8),
            text.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: 9),
            text.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            text.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            text.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4)
        ])
    }
}

@MainActor
private final class ScheduleRowCell: MarginedListCell {
    /// In the iPad column grid the row starts on the layout margin; in the phone list it keeps
    /// the list's own content margins.
    var alignsWithMargins = false {
        didSet {
            guard alignsWithMargins != oldValue else { return }
            leadingToMargin.isActive = !alignsWithMargins
            leadingToEdge.isActive = alignsWithMargins
            trailingToMargin.isActive = !alignsWithMargins
            trailingToEdge.isActive = alignsWithMargins
        }
    }

    private var leadingToMargin: NSLayoutConstraint!
    private var leadingToEdge: NSLayoutConstraint!
    private var trailingToMargin: NSLayoutConstraint!
    private var trailingToEdge: NSLayoutConstraint!
    private let dateBlock = UIView()
    private let weekdayLabel = UILabel()
    private let dayLabel = UILabel()
    private let titleLabel = UILabel()
    private let timeLabel = UILabel()
    private let metaLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateConfiguration(using state: UICellConfigurationState) {
        var background = UIBackgroundConfiguration.listCell().updated(for: state)
        background.backgroundColor = .clear
        backgroundConfiguration = background
    }

    func configure(with segment: ScheduleSegment) {
        weekdayLabel.text = Self.weekday.string(from: segment.startTime).uppercased()
        dayLabel.text = Self.day.string(from: segment.startTime)
        titleLabel.text = segment.title.isEmpty ? (segment.categoryName ?? String(localized: "Scheduled stream")) : segment.title
        var time = Self.time.string(from: segment.startTime)
        if let end = segment.endTime { time += " – " + Self.time.string(from: end) }
        timeLabel.text = time
        var meta: [String] = []
        if let category = segment.categoryName, !category.isEmpty { meta.append(category) }
        if segment.isRecurring { meta.append(String(localized: "Weekly")) }
        metaLabel.text = meta.dotted
        metaLabel.isHidden = meta.isEmpty
    }

    private func setUp() {
        dateBlock.backgroundColor = Theme.accent.withAlphaComponent(0.15)
        dateBlock.layer.cornerRadius = 10
        dateBlock.layer.cornerCurve = .continuous
        dateBlock.translatesAutoresizingMaskIntoConstraints = false

        weekdayLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .semibold), maximumPointSize: 14)
        weekdayLabel.textColor = Theme.accent
        weekdayLabel.textAlignment = .center
        dayLabel.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .bold), maximumPointSize: 25)
        dayLabel.textColor = Theme.primaryText
        dayLabel.textAlignment = .center

        let dateStack = UIStackView(arrangedSubviews: [weekdayLabel, dayLabel])
        dateStack.axis = .vertical
        dateStack.alignment = .center
        dateStack.spacing = 0
        dateStack.translatesAutoresizingMaskIntoConstraints = false
        dateBlock.addSubview(dateStack)

        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 22)
        titleLabel.textColor = Theme.primaryText
        timeLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .regular), maximumPointSize: 20)
        timeLabel.textColor = Theme.secondaryText
        metaLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .regular), maximumPointSize: 18)
        metaLabel.textColor = Theme.accent
        for label in [titleLabel, timeLabel, metaLabel] { label.numberOfLines = 2 }
        for label in [weekdayLabel, dayLabel, titleLabel, timeLabel, metaLabel] { label.adjustsFontForContentSizeCategory = true }

        let text = UIStackView(arrangedSubviews: [titleLabel, timeLabel, metaLabel])
        text.axis = .vertical
        text.spacing = 3
        text.alignment = .leading
        text.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(dateBlock)
        contentView.addSubview(text)

        leadingToMargin = dateBlock.leadingAnchor.constraint(equalTo: sides.leadingAnchor)
        leadingToEdge = dateBlock.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
        trailingToMargin = text.trailingAnchor.constraint(equalTo: sides.trailingAnchor)
        trailingToEdge = text.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        NSLayoutConstraint.activate([
            leadingToMargin,
            trailingToMargin,
            dateBlock.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            dateBlock.widthAnchor.constraint(equalToConstant: 54),
            dateBlock.heightAnchor.constraint(equalToConstant: 54),
            dateBlock.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 10),
            dateStack.centerXAnchor.constraint(equalTo: dateBlock.centerXAnchor),
            dateStack.centerYAnchor.constraint(equalTo: dateBlock.centerYAnchor),
            text.leadingAnchor.constraint(equalTo: dateBlock.trailingAnchor, constant: 14),
            text.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            text.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        ])
    }

    private static let weekday: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE"; return f }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d"; return f }()
    private static let time: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f }()
}

@MainActor
final class PaddedBadge: UILabel {
    private let insets = UIEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)

    override init(frame: CGRect) {
        super.init(frame: frame)
        font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        textColor = .white
        backgroundColor = UIColor.black.withAlphaComponent(0.75)
        layer.cornerRadius = 4
        layer.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
}
