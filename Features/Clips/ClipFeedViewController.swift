import AVFoundation
import Combine
import UIKit
import EmbrCore
import MidgarCore

/// A channel's clips as a vertical feed: one clip fills the screen and plays on a loop, a swipe moves to the next one,
/// which is already buffering. The feed starts on the clip that was tapped and keeps loading the channel's clips as the
/// viewer nears the end. Sound remembers its last setting; a tap pauses; the line at the bottom scrubs; the sides skip
/// ten seconds; holding speeds the clip up. Swiping down past the first clip, the close button or Escape leave.
@MainActor
final class ClipFeedViewController: UIViewController {
    private var clips: [Clip]
    private var currentIndex: Int
    private let pager: ClipPager?
    private let images: ImageLoading
    private let sources: ClipSourceCache
    private let hidden: HiddenClips
    private let filter: ContentFilter
    private let players = ClipPlayerWindow()
    private let layout = UICollectionViewFlowLayout()
    private var collectionView: UICollectionView!
    private let closeButton = UIButton(type: .system)
    private let muteButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let emptyView = EmptyStateView(
        symbol: "film.stack",
        message: String(localized: "No clips here yet.", comment: "Clip feed with nothing left to show")
    )
    private var cancellables = Set<AnyCancellable>()
    private var lastLaidOutSize: CGSize = .zero
    private var activationTask: Task<Void, Never>?
    private var loadingMore = false
    private var hasAppeared = false
    private var dismissing = false
    private var heldRate: Float?

    private static let neighbours = 1
    private static let lookahead = 3
    private static let dismissPull: CGFloat = 110
    private static let speeds: [Float] = [0.5, 1, 1.5, 2]
    private static let skipInterval: TimeInterval = 10
    private static let chromeButtonSide: CGFloat = 44
    private static let chromeGap: CGFloat = 8
    private static var chromeSymbol: UIImage.SymbolConfiguration {
        UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
    }

    init(
        clips: [Clip],
        startIndex: Int,
        pager: ClipPager?,
        images: ImageLoading = ImageLoader.shared,
        sources: ClipSourceCache = .shared,
        hidden: HiddenClips = HiddenClips(),
        settings: SettingsStore = .shared
    ) {
        let startID = clips.indices.contains(startIndex) ? clips[startIndex].id : nil
        let visible = hidden.visible(clips)
        self.clips = visible
        currentIndex = startID.flatMap { id in visible.firstIndex { $0.id == id } } ?? min(max(startIndex, 0), max(visible.count - 1, 0))
        self.pager = pager
        self.images = images
        self.sources = sources
        self.hidden = hidden
        filter = settings.current.makeContentFilter()
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalPresentationCapturesStatusBarAppearance = true
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        activationTask?.cancel()
        players.tearDown()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { OrientationCoordinator.mask }
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        buildCollectionView()
        buildChrome()
        bind()
        guard !clips.isEmpty else {
            showEmptyState()
            return
        }
        let upcoming = Array(clips.dropFirst(currentIndex).prefix(Self.lookahead + 1))
        Task { await sources.prefetch(upcoming) }
        MidgarLog.info("clip feed opened at \(currentIndex) of \(clips.count)", category: .playback)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = collectionView.bounds.size
        guard !clips.isEmpty, size != lastLaidOutSize, size.width > 0, size.height > 0 else { return }
        lastLaidOutSize = size
        layout.itemSize = size
        layout.invalidateLayout()
        collectionView.layoutIfNeeded()
        collectionView.contentOffset = CGPoint(x: 0, y: CGFloat(currentIndex) * size.height)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("clips", feature: true)
        PlaybackSession.shared.setSuppressed(true)
        guard !clips.isEmpty else { return }
        becomeFirstResponder()
        activateAudioSession()
        if hasAppeared {
            players.resumeIfAllowed()
            cell(for: clips[currentIndex].id)?.showChromeTemporarily()
        } else {
            hasAppeared = true
            activate(currentIndex)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        restoreHeldRate()
        players.suspend()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil else { return }
        PlaybackSession.shared.setSuppressed(false)
        activationTask?.cancel()
        players.tearDown()
    }

    override var keyCommands: [UIKeyCommand]? {
        let next = UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(nextClip))
        next.discoverabilityTitle = String(localized: "Next Clip", comment: "Keyboard shortcut in the clip feed")
        let previous = UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(previousClip))
        previous.discoverabilityTitle = String(localized: "Previous Clip", comment: "Keyboard shortcut in the clip feed")
        let pause = UIKeyCommand(input: " ", modifierFlags: [], action: #selector(togglePlaybackKey))
        pause.discoverabilityTitle = String(localized: "Play or Pause", comment: "Keyboard shortcut in the clip feed")
        let backward = UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(skipBackwardKey))
        backward.discoverabilityTitle = String(localized: "Back 10 Seconds", comment: "Keyboard shortcut in the clip feed")
        let forward = UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(skipForwardKey))
        forward.discoverabilityTitle = String(localized: "Forward 10 Seconds", comment: "Keyboard shortcut in the clip feed")
        let mute = UIKeyCommand(input: "m", modifierFlags: [], action: #selector(toggleMute))
        mute.discoverabilityTitle = String(localized: "Mute or Unmute", comment: "Keyboard shortcut in the clip feed")
        let close = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close))
        close.discoverabilityTitle = String(localized: "Close", comment: "Keyboard shortcut in the clip feed")
        [next, previous, pause, backward, forward, mute, close].forEach { $0.wantsPriorityOverSystemBehavior = true }
        return [next, previous, pause, backward, forward, mute, close]
    }

    private func buildCollectionView() {
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .black
        collectionView.isPagingEnabled = true
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never // duo-audit:ignore full-bleed paging clip player; its chrome is inset in the safe area
        collectionView.decelerationRate = .fast
        collectionView.register(ClipFeedCell.self, forCellWithReuseIdentifier: ClipFeedCell.reuseIdentifier)
        collectionView.dataSource = self
        collectionView.prefetchDataSource = self
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func buildChrome() {
        configureChromeButton(closeButton, symbol: "xmark", label: String(localized: "Close", comment: "Clip feed close button"), tint: .white)
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        configureChromeButton(muteButton, symbol: muteSymbol, label: muteLabel, tint: muteTint)
        muteButton.addTarget(self, action: #selector(toggleMute), for: .touchUpInside)
        configureChromeButton(moreButton, symbol: "ellipsis", label: String(localized: "More Options", comment: "Clip feed menu button"), tint: .white)
        moreButton.showsMenuAsPrimaryAction = true
        updateMoreMenu()
        titleLabel.text = String(localized: "Clips", comment: "Clip feed title")
        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 17, weight: .bold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.55
        titleLabel.layer.shadowRadius = 6
        titleLabel.layer.shadowOffset = .zero
        [closeButton, muteButton, moreButton, titleLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        let guide = view.safeAreaLayoutGuide
        let chromeGuide = UILayoutGuide()
        view.addLayoutGuide(chromeGuide)
        let chromeWidth = chromeGuide.widthAnchor.constraint(equalTo: guide.widthAnchor)
        chromeWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            chromeGuide.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            chromeGuide.widthAnchor.constraint(lessThanOrEqualToConstant: ClipFeedCell.columnWidth),
            chromeWidth,
            closeButton.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            closeButton.leadingAnchor.constraint(equalTo: chromeGuide.leadingAnchor, constant: Self.chromeGap),
            closeButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            closeButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            muteButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            muteButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -Self.chromeGap),
            muteButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            muteButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            moreButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            moreButton.trailingAnchor.constraint(equalTo: chromeGuide.trailingAnchor, constant: -Self.chromeGap),
            moreButton.widthAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            moreButton.heightAnchor.constraint(equalToConstant: Self.chromeButtonSide),
            titleLabel.centerXAnchor.constraint(equalTo: chromeGuide.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor, constant: Self.chromeGap),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: muteButton.leadingAnchor, constant: -Self.chromeGap),
        ])
    }

    private func configureChromeButton(_ button: UIButton, symbol: String, label: String, tint: UIColor) {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .glass()
        } else {
            configuration = .plain()
            configuration.background.backgroundColor = UIColor.black.withAlphaComponent(0.38)
            configuration.background.strokeColor = UIColor.white.withAlphaComponent(0.14)
            configuration.background.strokeWidth = 0.5
        }
        configuration.image = UIImage(systemName: symbol, withConfiguration: Self.chromeSymbol)
        configuration.baseForegroundColor = tint
        configuration.contentInsets = .zero
        configuration.cornerStyle = .capsule
        button.configuration = configuration
        button.accessibilityLabel = label
        button.isPointerInteractionEnabled = true
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.28
        button.layer.shadowRadius = 8
        button.layer.shadowOffset = CGSize(width: 0, height: 2)
    }

    private var muteSymbol: String { players.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill" }
    private var muteTint: UIColor { players.isMuted ? Theme.accent : .white }
    private var muteLabel: String {
        players.isMuted
            ? String(localized: "Unmute", comment: "Clip feed sound button")
            : String(localized: "Mute", comment: "Clip feed sound button")
    }

    private func updateMuteButton() {
        guard var configuration = muteButton.configuration else { return }
        configuration.image = UIImage(systemName: muteSymbol, withConfiguration: Self.chromeSymbol)
        configuration.baseForegroundColor = muteTint
        muteButton.configuration = configuration
        muteButton.accessibilityLabel = muteLabel
    }

    private func bind() {
        players.progress
            .sink { [weak self] progress in
                self?.cell(for: progress.clipID)?.setProgress(progress.fraction, current: progress.current, duration: progress.duration)
            }
            .store(in: &cancellables)
        players.buffering
            .sink { [weak self] buffering in
                guard let self, self.clips.indices.contains(self.currentIndex) else { return }
                self.cell(for: self.clips[self.currentIndex].id)?.setBuffering(buffering)
            }
            .store(in: &cancellables)
        players.failed
            .sink { [weak self] clipID in self?.handleFailure(clipID) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.players.suspend() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                guard let self, self.viewIfLoaded?.window != nil else { return }
                self.players.resumeIfAllowed()
            }
            .store(in: &cancellables)
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            MidgarLog.notice("clip feed audio session not activated: \(error)", category: .playback)
        }
    }

    private func showEmptyState() {
        collectionView.isHidden = true
        muteButton.isHidden = true
        moreButton.isHidden = true
        emptyView.isAccessibilityElement = false
        emptyView.setAction(title: String(localized: "Close", comment: "Clip feed empty state button"), footnote: nil) { [weak self] in
            self?.close()
        }
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyView)
        NSLayoutConstraint.activate([
            emptyView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyView.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
        ])
        [closeButton, titleLabel].forEach { view.bringSubviewToFront($0) }
        UIAccessibility.post(notification: .screenChanged, argument: emptyView)
    }

    /// Makes the clip at `index` the one on screen: it plays, its neighbours get players and start buffering, the next
    /// few resolve their addresses, and every other player is let go.
    private func activate(_ index: Int) {
        guard clips.indices.contains(index) else { return }
        currentIndex = index
        let clip = clips[index]
        let window = neighbourhood(of: index)
        players.keep(only: Set(window.map(\.id)))
        let upcoming = Array(clips.dropFirst(index + 1).prefix(Self.lookahead))
        Task { await sources.prefetch(upcoming) }
        updateMoreMenu()
        activationTask?.cancel()
        activationTask = Task { [weak self] in
            guard let self else { return }
            await self.preparePlayer(for: clip, makeActive: true)
            for neighbour in window where neighbour.id != clip.id {
                guard !Task.isCancelled else { return }
                await self.preparePlayer(for: neighbour, makeActive: false)
            }
        }
        loadMoreIfNeeded(near: index)
    }

    private func neighbourhood(of index: Int) -> [Clip] {
        let lower = max(0, index - Self.neighbours)
        let upper = min(clips.count - 1, index + Self.neighbours)
        guard lower <= upper else { return [] }
        return Array(clips[lower...upper])
    }

    private func preparePlayer(for clip: Clip, makeActive: Bool) async {
        guard let url = await sources.url(for: clip) else {
            cell(for: clip.id)?.showError(true)
            return
        }
        guard !Task.isCancelled else { return }
        let player = players.player(for: clip.id, url: url)
        if let cell = cell(for: clip.id), !cell.hasPlayer {
            cell.attach(player)
        }
        guard makeActive, clips.indices.contains(currentIndex), clips[currentIndex].id == clip.id else { return }
        players.activate(clip.id)
        if let cell = cell(for: clip.id) {
            cell.setBuffering(false)
            cell.showPaused(false, animated: false)
            cell.showChromeTemporarily()
        }
    }

    private func handleFailure(_ clipID: String) {
        Task { await sources.forget(clipID) }
        cell(for: clipID)?.setBuffering(false)
        cell(for: clipID)?.showError(true)
    }

    private func loadMoreIfNeeded(near index: Int) {
        guard let pager, pager.hasMore, !loadingMore, index >= clips.count - 4 else { return }
        loadingMore = true
        Task { [weak self] in
            guard let self else { return }
            let fresh = await pager.next()
            self.loadingMore = false
            let known = Set(self.clips.map(\.id))
            let added = self.hidden.visible(fresh).filter { !known.contains($0.id) }
            guard !added.isEmpty else { return }
            let start = self.clips.count
            self.clips.append(contentsOf: added)
            let paths = (start..<self.clips.count).map { IndexPath(item: $0, section: 0) }
            UIView.performWithoutAnimation { self.collectionView.insertItems(at: paths) }
            MidgarLog.info("clip feed loaded \(added.count) more, \(self.clips.count) in all", category: .playback)
        }
    }

    private func cell(for clipID: String) -> ClipFeedCell? {
        guard let index = clips.firstIndex(where: { $0.id == clipID }) else { return nil }
        return collectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? ClipFeedCell
    }

    private var currentClip: Clip? {
        clips.indices.contains(currentIndex) ? clips[currentIndex] : nil
    }

    private func settle() {
        let height = collectionView.bounds.height
        guard height > 0 else { return }
        let index = Int((collectionView.contentOffset.y / height).rounded())
        guard clips.indices.contains(index), index != currentIndex else { return }
        Haptics.selection()
        activate(index)
    }

    private func move(by delta: Int) -> Bool {
        let target = currentIndex + delta
        guard clips.indices.contains(target) else { return false }
        collectionView.setContentOffset(CGPoint(x: 0, y: CGFloat(target) * collectionView.bounds.height), animated: !UIAccessibility.isReduceMotionEnabled)
        if UIAccessibility.isReduceMotionEnabled { activate(target) }
        UIAccessibility.post(notification: .pageScrolled, argument: String(localized: "Clip \(target + 1) of \(clips.count)", comment: "VoiceOver page announcement in the clip feed"))
        return true
    }

    private func skip(by seconds: TimeInterval) {
        guard isFirstResponder, viewIfLoaded?.window != nil, let clip = currentClip else { return }
        let duration = players.duration
        guard duration > 0 else { return }
        let target = min(max(players.currentTime + seconds, 0), duration)
        players.seek(clip.id, to: target / duration, commit: true)
        cell(for: clip.id)?.showChromeTemporarily()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "\(ClipTime.string(target)) of \(ClipTime.string(duration))", comment: "VoiceOver: where a skip landed in a clip"))
        Haptics.impact(.light)
    }

    private func restoreHeldRate() {
        guard let rate = heldRate else { return }
        heldRate = nil
        players.setRate(rate)
    }

    @objc private func nextClip() { _ = move(by: 1) }
    @objc private func previousClip() { _ = move(by: -1) }

    @objc private func togglePlaybackKey() {
        guard let clip = currentClip, let cell = cell(for: clip.id) else { return }
        clipCellDidTogglePlayback(cell)
    }

    @objc private func skipBackwardKey() { skip(by: -Self.skipInterval) }
    @objc private func skipForwardKey() { skip(by: Self.skipInterval) }

    @objc private func toggleMute() {
        players.setMuted(!players.isMuted)
        updateMuteButton()
        Haptics.impact(.light)
    }

    @objc private func close() {
        guard !dismissing else { return }
        dismissing = true
        restoreHeldRate()
        players.suspend()
        dismiss(animated: true)
    }

    private func updateMoreMenu() {
        moreButton.menu = makeMoreMenu()
    }

    private func makeMoreMenu() -> UIMenu {
        let speeds = Self.speeds.map { speed in
            UIAction(title: speedTitle(speed), state: players.rate == speed ? .on : .off) { [weak self] _ in
                self?.players.setRate(speed)
                Haptics.selection()
                self?.updateMoreMenu()
            }
        }
        let speedsMenu = UIMenu(title: String(localized: "Playback Speed", comment: "Clip feed menu"), children: speeds)
        let copy = UIAction(title: String(localized: "Copy Link", comment: "Clip feed menu"), image: UIImage(systemName: "link")) { [weak self] _ in
            guard let self, let clip = self.currentClip else { return }
            self.copyLink(clip)
        }
        let report = UIAction(
            title: String(localized: "Report Clip", comment: "Clip feed menu"),
            image: UIImage(systemName: "flag"),
            attributes: .destructive
        ) { [weak self] _ in
            guard let self, let clip = self.currentClip else { return }
            self.report(clip)
        }
        return UIMenu(children: [
            speedsMenu,
            UIMenu(title: "", options: .displayInline, children: [copy, report]),
        ])
    }

    private func speedTitle(_ speed: Float) -> String {
        switch speed {
        case 0.5: String(localized: "0.5×", comment: "Clip feed playback speed")
        case 1: String(localized: "1×", comment: "Clip feed playback speed")
        case 1.5: String(localized: "1.5×", comment: "Clip feed playback speed")
        default: String(localized: "2×", comment: "Clip feed playback speed")
        }
    }

    private func copyLink(_ clip: Clip) {
        guard let url = clip.url ?? URL(string: "https://clips.twitch.tv/\(clip.id)") else { return }
        UIPasteboard.general.url = url
        Haptics.notify(.success)
    }
}

extension ClipFeedViewController: UICollectionViewDataSource, UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        clips.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ClipFeedCell.reuseIdentifier, for: indexPath) as? ClipFeedCell else {
            return UICollectionViewCell()
        }
        let clip = clips[indexPath.item]
        cell.delegate = self
        cell.configure(with: clip, images: images, hidesTitle: filter.shouldHide(clip.title))
        if let player = players.existingPlayer(for: clip.id) {
            cell.attach(player)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let urls = indexPaths.compactMap { clips.indices.contains($0.item) ? clips[$0.item].thumbnailURL : nil }
        images.prefetch(urls)
    }
}

extension ClipFeedViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? ClipFeedCell, clips.indices.contains(indexPath.item) else { return }
        if !cell.hasPlayer, let player = players.existingPlayer(for: clips[indexPath.item].id) {
            cell.attach(player)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? ClipFeedCell else { return }
        cell.setBuffering(false)
        cell.attach(nil)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        settle()
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        if currentIndex == 0, scrollView.contentOffset.y < -Self.dismissPull {
            close()
        }
    }
}

extension ClipFeedViewController: ClipFeedCellDelegate {
    func clipCellDidTogglePlayback(_ cell: ClipFeedCell) {
        guard let clip = cell.clip, clips.indices.contains(currentIndex), clips[currentIndex].id == clip.id else { return }
        players.togglePlayback()
        cell.showPaused(!players.isPlaying, animated: true)
        Haptics.impact(.light)
    }

    func clipCellDidTapShare(_ cell: ClipFeedCell, clip: Clip) {
        guard let url = clip.url ?? URL(string: "https://clips.twitch.tv/\(clip.id)") else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = cell
        sheet.popoverPresentationController?.sourceRect = CGRect(x: cell.bounds.maxX - 60, y: cell.bounds.maxY - 160, width: 48, height: 48)
        present(sheet, animated: true)
    }

    func clipCellDidTapMore(_ cell: ClipFeedCell, clip: Clip) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        if clip.url != nil {
            sheet.addAction(UIAlertAction(title: String(localized: "Copy Link", comment: "Clip feed menu"), style: .default) { [weak self] _ in
                self?.copyLink(clip)
            })
            sheet.addAction(UIAlertAction(title: String(localized: "Open on Twitch", comment: "Clip feed menu"), style: .default) { [weak self] _ in
                guard let url = clip.url else { return }
                self?.openWebLink(url)
            })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Report Clip", comment: "Clip feed menu"), style: .destructive) { [weak self] _ in
            self?.report(clip)
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = cell
        sheet.popoverPresentationController?.sourceRect = CGRect(x: cell.bounds.maxX - 60, y: cell.bounds.maxY - 110, width: 48, height: 48)
        present(sheet, animated: true)
    }

    /// Sends the clip to Embr's review queue and takes it out of the feed and every clip list on this device
    /// (App Store Guideline 1.2), moving on to the next clip.
    private func report(_ clip: Clip) {
        hidden.hide(clip.id)
        Task {
            await ReportClient.shared.submit(
                WorkerAPI.ReportRequest(
                    channel: clip.broadcasterName,
                    messageID: "clip:\(clip.id)",
                    authorID: nil,
                    authorLogin: clip.creatorName,
                    reason: "Clip reported",
                    text: clip.title
                )
            )
        }
        Haptics.notify(.success)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Clip reported and hidden.", comment: "VoiceOver announcement after reporting a clip"))
        guard let index = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        clips.remove(at: index)
        players.keep(only: Set(neighbourhood(of: min(currentIndex, max(clips.count - 1, 0))).map(\.id)))
        collectionView.deleteItems(at: [IndexPath(item: index, section: 0)])
        guard !clips.isEmpty else {
            close()
            return
        }
        let next = min(index, clips.count - 1)
        currentIndex = -1
        collectionView.layoutIfNeeded()
        collectionView.contentOffset = CGPoint(x: 0, y: CGFloat(next) * collectionView.bounds.height)
        activate(next)
    }

    func clipCellDidRequestRetry(_ cell: ClipFeedCell, clip: Clip) {
        Task { [weak self] in
            guard let self else { return }
            await self.sources.forget(clip.id)
            self.players.keep(only: Set(self.neighbourhood(of: self.currentIndex).map(\.id)).subtracting([clip.id]))
            cell.attach(nil)
            await self.preparePlayer(for: clip, makeActive: self.clips[self.currentIndex].id == clip.id)
        }
    }

    func clipCell(_ cell: ClipFeedCell, didScrubTo fraction: Double, clip: Clip, commit: Bool) {
        players.seek(clip.id, to: fraction, commit: commit)
    }

    func clipCell(_ cell: ClipFeedCell, skipBy seconds: TimeInterval, clip: Clip) {
        guard clips.indices.contains(currentIndex), clips[currentIndex].id == clip.id else { return }
        let duration = players.duration
        guard duration > 0 else { return }
        let target = min(max(players.currentTime + seconds, 0), duration)
        players.seek(clip.id, to: target / duration, commit: true)
    }

    func clipCellDidBeginHold(_ cell: ClipFeedCell, clip: Clip) {
        guard heldRate == nil, clips.indices.contains(currentIndex), clips[currentIndex].id == clip.id else { return }
        heldRate = players.rate
        players.setRate(2)
    }

    func clipCellDidEndHold(_ cell: ClipFeedCell, clip: Clip) {
        restoreHeldRate()
    }

    func clipCell(_ cell: ClipFeedCell, scrollBy direction: UIAccessibilityScrollDirection) -> Bool {
        switch direction {
        case .up, .next: move(by: 1)
        case .down, .previous: move(by: -1)
        default: false
        }
    }
}

/// The rest of a channel's clips, a page at a time, for the feed to keep going past what the list had loaded.
@MainActor
final class ClipPager {
    private let api: TwitchAPIProviding
    private let broadcasterID: String
    private var cursor: String?
    private(set) var hasMore: Bool

    init(api: TwitchAPIProviding, broadcasterID: String, cursor: String?, hasMore: Bool) {
        self.api = api
        self.broadcasterID = broadcasterID
        self.cursor = cursor
        self.hasMore = hasMore && cursor != nil
    }

    func next() async -> [Clip] {
        guard hasMore else { return [] }
        do {
            let page = try await api.clips(broadcasterID: broadcasterID, after: cursor, first: 20)
            cursor = page.cursor
            hasMore = page.cursor != nil
            return page.items
        } catch {
            MidgarLog.notice("clip feed page for \(broadcasterID) failed: \(error)", category: .api)
            return []
        }
    }
}
