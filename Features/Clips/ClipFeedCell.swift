import AVFoundation
import UIKit
import EmbrCore

/// A clip's length or position as `m:ss`, or `h:mm:ss` past an hour.
enum ClipTime {
    static func string(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainder = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%d:%02d", minutes, remainder)
    }
}

@MainActor
protocol ClipFeedCellDelegate: AnyObject {
    func clipCellDidTogglePlayback(_ cell: ClipFeedCell)
    func clipCellDidTapShare(_ cell: ClipFeedCell, clip: Clip)
    func clipCellDidTapMore(_ cell: ClipFeedCell, clip: Clip)
    func clipCellDidTapSave(_ cell: ClipFeedCell, clip: Clip)
    func clipCellDidRequestRetry(_ cell: ClipFeedCell, clip: Clip)
    func clipCell(_ cell: ClipFeedCell, didScrubTo fraction: Double, clip: Clip, commit: Bool)
    func clipCell(_ cell: ClipFeedCell, skipBy seconds: TimeInterval, clip: Clip)
    func clipCellDidBeginHold(_ cell: ClipFeedCell, clip: Clip)
    func clipCellDidEndHold(_ cell: ClipFeedCell, clip: Clip)
    func clipCell(_ cell: ClipFeedCell, scrollBy direction: UIAccessibilityScrollDirection) -> Bool
    /// The page's own chrome faded or came back, so the room's bar can follow it.
    func clipCell(_ cell: ClipFeedCell, didChangeChrome visible: Bool)
    func clipCell(_ cell: ClipFeedCell, didOpenChannel link: ClipChannelLink)
}

/// One clip: on a phone it fills the screen in a column no wider than a tablet column, and on an iPad window it is a
/// 16:9 card in the feed's horizontal carousel. Either way the video sits over a blurred, enlarged copy of its
/// thumbnail, the thumbnail itself shows until the first frame is ready, and what the clip is runs along the bottom
/// with a progress line that can be dragged. Tapping the sides skips, holding speeds the clip up, and the chrome steps
/// aside while a full-screen clip plays.
@MainActor
final class ClipFeedCell: UICollectionViewCell {
    static let reuseIdentifier = "ClipFeedCell"
    static let cardCornerRadius: CGFloat = 20

    weak var delegate: ClipFeedCellDelegate?
    private(set) var clip: Clip?
    private(set) var isCard = false
    private(set) var carouselDistance: CGFloat = 0

    private let backdrop = UIImageView()
    private let backdropBlur = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
    private let column = UIView()
    private let playerView = ClipPlayerView()
    private let poster = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let pauseGlyph = UIImageView(image: UIImage(systemName: "play.fill"))
    private let topShade = GradientView(colors: [UIColor.black.withAlphaComponent(0.66), .clear])
    private let bottomShade = GradientView(colors: [.clear, UIColor.black.withAlphaComponent(0.82)])
    private let channelButton = ClipChannelButton()
    private let liveBadge = LiveBadgeView()
    private let channelRow = UIStackView()
    private var channelLink: ClipChannelLink?
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    let saveButton = ClipRailButton(symbol: LibraryActions.unsavedSymbol, title: ClipFeedCell.saveCaption(saved: false))
    let notePill = ClipPill(frame: .zero)
    var isSaved = false
    private let shareButton = ClipRailButton(symbol: "square.and.arrow.up", title: String(localized: "Share", comment: "Clip feed button"))
    private let moreButton = ClipRailButton(symbol: "ellipsis", title: String(localized: "More", comment: "Clip feed button"))
    private let infoStack = UIStackView()
    private let rail = UIStackView()
    private let progressRow = UIStackView()
    private let timeRow = UIStackView()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private let progressKnob = UIView()
    private let elapsedLabel = UILabel()
    private let durationLabel = UILabel()
    private let scrubArea = UIView()
    private let skipPill = ClipPill(frame: .zero)
    private let holdPill = ClipPill(frame: .zero)
    private let errorCard = UIView()
    private let errorGlass = Glass.view(cornerRadius: 22, tint: UIColor.black.withAlphaComponent(0.35))
    private let errorStack = UIStackView()
    private let errorLabel = UILabel()
    private let retryButton = UIButton(configuration: .filled())
    private var progressFillWidth: NSLayoutConstraint!
    private var skipPillLeading: NSLayoutConstraint!
    private var skipPillTrailing: NSLayoutConstraint!
    private var columnMaxWidth: NSLayoutConstraint!
    private var progressBottom: NSLayoutConstraint!
    private var infoTrailingToRail: NSLayoutConstraint!
    private var infoTrailingToColumn: NSLayoutConstraint!
    private(set) var skipInterval: TimeInterval = 10
    private(set) var holdRate: Float = 2
    private(set) var autoHideDelay: TimeInterval? = 4
    private(set) var railShowsShare = true
    private(set) var railShowsMore = true
    private var shadowPathFor: CGSize = .zero
    private var topShadeHeight: NSLayoutConstraint!
    private var bottomShadeGap: NSLayoutConstraint!
    private var readyObservation: NSKeyValueObservation?
    private var posterTask: Task<Void, Never>?
    private var skipPillTask: Task<Void, Never>?
    private var chromeHideTimer: Timer?
    private var duration: TimeInterval = 0
    private var fraction: Double = 0
    private var lastTickFraction: Double = 0
    private var scrubbing = false
    private var paused = false
    private var holding = false
    private var stalled = false
    private var errorVisible = false
    private var chromeVisible = true
    private var allowsAutoHide = false
    private var isHeldForGate = false

    static let columnWidth: CGFloat = 560
    private static let shadeTop: CGFloat = 140
    private static let shadeBottom: CGFloat = 80
    private static let cardShadeTop: CGFloat = 72
    private static let cardShadeBottom: CGFloat = 48

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black
        contentView.clipsToBounds = true
        buildViews()
        buildGestures()
        isAccessibilityElement = true
        accessibilityTraits = [.startsMediaSession]
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: ClipFeedCell, _) in
            self.applyTextLineLimits()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        posterTask?.cancel()
        skipPillTask?.cancel()
        chromeHideTimer?.invalidate()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        posterTask?.cancel()
        posterTask = nil
        skipPillTask?.cancel()
        skipPillTask = nil
        chromeHideTimer?.invalidate()
        chromeHideTimer = nil
        attach(nil)
        clip = nil
        channelLink = nil
        poster.image = nil
        backdrop.image = nil
        poster.alpha = 1
        skipPill.alpha = 0
        holdPill.alpha = 0
        notePill.alpha = 0
        duration = 0
        fraction = 0
        lastTickFraction = 0
        scrubbing = false
        holding = false
        stalled = false
        errorVisible = false
        allowsAutoHide = false
        chromeVisible = true
        isHeldForGate = false
        playerView.isHidden = false
        applyCarouselDistance(0)
        applyChromeVisibility(true, animated: false)
        setProgress(0)
        showError(false)
        showPaused(false, animated: false)
    }

    /// Applies the viewer's playback preferences to this page: the skip distance, hold speed and when the chrome hides.
    func setPlaybackOptions(skip: TimeInterval, holdRate: Float, autoHideDelay: TimeInterval?) {
        let autoHideChanged = self.autoHideDelay != autoHideDelay
        skipInterval = skip
        self.holdRate = holdRate
        self.autoHideDelay = autoHideDelay
        applyPlaybackHint()
        guard autoHideChanged else { return }
        if autoHideDelay == nil {
            chromeHideTimer?.invalidate()
            chromeHideTimer = nil
        } else {
            scheduleChromeHideIfAllowed()
        }
    }

    /// Chooses which side-rail actions this page offers: both on a sheet, Share alone in the room's portrait
    /// feed, and neither when the room's landscape deck already carries them.
    func setRail(showsShare: Bool, showsMore: Bool) {
        guard railShowsShare != showsShare || railShowsMore != showsMore else { return }
        railShowsShare = showsShare
        railShowsMore = showsMore
        shareButton.isHidden = !showsShare
        saveButton.isHidden = !showsShare
        moreButton.isHidden = !showsMore
        infoTrailingToRail.isActive = railShowsShare || railShowsMore
        infoTrailingToColumn.isActive = !(railShowsShare || railShowsMore)
        applyRailVisibility()
        setNeedsLayout()
    }

    private var hasRailActions: Bool { railShowsShare || railShowsMore }

    private func applyRailVisibility() {
        let hidden = !hasRailActions || errorVisible || (isCard && carouselDistance > 0.2)
        rail.isHidden = hidden
        rail.isUserInteractionEnabled = !hidden
    }

    private func applyPlaybackHint() {
        accessibilityHint = String(
            localized: "Double-tap to pause or play. Double-tap either side to skip \(Int(skipInterval.rounded())) seconds. Swipe up with three fingers for the next clip.",
            comment: "VoiceOver hint in the clip feed"
        )
    }

    /// Shows `clip`. A title the viewer's content filter would hide in chat is replaced by a note, and the clip still plays.
    func configure(with clip: Clip, images: ImageLoading, hidesTitle: Bool, saved: Bool = false) {
        self.clip = clip
        applyTextLineLimits()
        setSaved(saved, announce: false)
        channelLink = nil
        titleLabel.text = hidesTitle ? String(localized: "Title hidden by your content filter", comment: "Clip feed, filtered title") : clip.title
        metaLabel.text = [
            String(localized: "Clipped by \(clip.creatorName)", comment: "Clip feed, who made the clip"),
            MediaRowCell.views(clip.viewCount),
            MediaRowCell.relative(clip.createdAt),
        ].dotted
        duration = clip.duration.isFinite && clip.duration > 0 ? clip.duration : 0
        applyProgress(0, current: 0)
        accessibilityValue = metaLabel.text
        applyPlaybackHint()
        applyChannel()
        spinner.startAnimating()
        guard let url = clip.thumbnailURL else { return }
        if let cached = images.cachedImage(for: url) {
            poster.image = cached
            backdrop.image = Self.blurredBackdrop(cached) ?? cached
            return
        }
        posterTask = Task { [weak self] in
            let image = await images.image(for: url, targetScale: 1)
            guard !Task.isCancelled, let self, self.clip?.id == clip.id else { return }
            self.poster.image = image
            self.backdrop.image = image.flatMap { Self.blurredBackdrop($0) } ?? image
        }
    }

    /// Links the channel's name to its page, with the live badge when it is on air now. A page opened
    /// from a channel, or one whose channel the follow list has not named yet, shows the name alone.
    func setChannelLink(_ link: ClipChannelLink?) {
        guard link != channelLink else { return }
        channelLink = link
        applyChannel()
    }

    private func applyChannel() {
        guard let clip else { return }
        let live = channelLink?.isLive ?? false
        channelButton.set(name: clip.broadcasterName, opens: channelLink != nil)
        liveBadge.isHidden = !live
        let channel = live ? "\(clip.broadcasterName), \(String(localized: "LIVE"))" : clip.broadcasterName
        accessibilityLabel = "\(channel), \(titleLabel.text ?? "")"
        var actions = [
            UIAccessibilityCustomAction(name: LibraryActions.saveTitle(saved: isSaved)) { [weak self] _ in
                guard let self, let clip = self.clip else { return false }
                self.delegate?.clipCellDidTapSave(self, clip: clip)
                return true
            },
            UIAccessibilityCustomAction(name: String(localized: "Share", comment: "Clip feed button")) { [weak self] _ in
                guard let self, let clip = self.clip else { return false }
                self.delegate?.clipCellDidTapShare(self, clip: clip)
                return true
            },
            UIAccessibilityCustomAction(name: String(localized: "More", comment: "Clip feed button")) { [weak self] _ in
                guard let self, let clip = self.clip else { return false }
                self.delegate?.clipCellDidTapMore(self, clip: clip)
                return true
            },
        ]
        if channelLink != nil {
            actions.insert(UIAccessibilityCustomAction(name: String(localized: "Open Channel")) { [weak self] _ in
                self?.openChannel()
                return self?.channelLink != nil
            }, at: 0)
        }
        accessibilityCustomActions = actions
    }

    private func openChannel() {
        guard let channelLink else { return }
        Haptics.selection()
        delegate?.clipCell(self, didOpenChannel: channelLink)
    }

    /// The blurred letterbox picture, made once per image and kept: a live blur view under a
    /// running player is a full-screen re-composite every frame.
    private static let blurredCache: NSCache<NSNumber, UIImage> = {
        let cache = NSCache<NSNumber, UIImage>()
        cache.countLimit = 48
        return cache
    }()

    private static func blurredBackdrop(_ image: UIImage) -> UIImage? {
        let key = NSNumber(value: image.hashValue)
        if let cached = blurredCache.object(forKey: key) { return cached }
        guard let blurred = ClipBackdrop.blurred(image) else { return nil }
        blurredCache.setObject(blurred, forKey: key)
        return blurred
    }

    /// Lays the clip out as a 16:9 card in the tablet carousel, or as the phone's full-screen page.
    /// Room chrome sits under the page (the order control), so the scrubber and its labels step up
    /// out of its way rather than sharing the last few points.
    func setBottomReserve(_ points: CGFloat) {
        guard progressBottom.constant != -16 - points else { return }
        progressBottom.constant = -16 - points
        setNeedsLayout()
    }

    func setCard(_ card: Bool) {
        guard card != isCard else { return }
        isCard = card
        columnMaxWidth.constant = card ? ClipFeedMetrics.maximumCardWidth : Self.columnWidth
        topShadeHeight.constant = card ? Self.cardShadeTop : Self.shadeTop
        bottomShadeGap.constant = card ? -Self.cardShadeBottom : -Self.shadeBottom
        contentView.layer.cornerRadius = card ? Self.cardCornerRadius : 0
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = card ? 1 : 0
        contentView.layer.borderColor = UIColor.white.withAlphaComponent(0.1).cgColor
        backdropBlur.isHidden = true
        backdrop.alpha = card ? 0.45 : 1
        rail.spacing = card ? 14 : 22
        applyRailVisibility()
        applyTextLineLimits()
        hoverStyle = card ? UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: Self.cardCornerRadius)) : nil
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = card ? 26 : 0
        layer.shadowOffset = CGSize(width: 0, height: 12)
        layer.masksToBounds = false
        applyCarouselDistance(0)
        if card {
            allowsAutoHide = isRoom
            setChromeVisible(true, animated: false)
        }
        setNeedsLayout()
    }

    /// Large type gets another line of a card's title, so the card stays legible instead of truncating the clip's name.
    private func applyTextLineLimits() {
        let accessibility = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        titleLabel.numberOfLines = isCard ? (accessibility ? 3 : 2) : 3
        metaLabel.numberOfLines = traitCollection.stacksRows ? 0 : 2
    }

    /// Dims and shrinks a card by how far its centre is from the carousel's centre, so the focused clip reads first.
    func setCarouselDistance(_ distance: CGFloat) {
        guard isCard else { return }
        applyCarouselDistance(min(max(distance, 0), 1))
    }

    private func applyCarouselDistance(_ distance: CGFloat) {
        carouselDistance = distance
        channelRow.isUserInteractionEnabled = !isCard || distance <= 0.2
        guard isCard else {
            contentView.transform = .identity
            contentView.alpha = 1
            layer.shadowOpacity = 0
            return
        }
        let scale = Motion.reduced ? 1 : 1 - 0.05 * distance
        contentView.transform = CGAffineTransform(scaleX: scale, y: scale)
        contentView.alpha = 1 - 0.45 * distance
        layer.shadowOpacity = Float(0.34 - 0.16 * distance)
        contentView.layer.borderColor = UIColor.white.withAlphaComponent(0.1 + 0.06 * (1 - distance)).cgColor
        applyRailVisibility()
    }

    /// Puts a player on screen, or takes it off with nil. The thumbnail stays until the player has a frame to show.
    func attach(_ player: AVPlayer?) {
        readyObservation?.invalidate()
        readyObservation = nil
        playerView.playerLayer.player = player
        playerView.isHidden = isHeldForGate
        guard player != nil else {
            poster.alpha = 1
            return
        }
        readyObservation = playerView.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            Task { @MainActor in self?.showReady(ready) }
        }
    }

    var hasPlayer: Bool { playerView.playerLayer.player != nil }

    var attachedPlayer: AVPlayer? { playerView.playerLayer.player }

    /// Leaves the player layer out of the compositor and shows the clip's poster while the gate is on screen. A paused
    /// `AVPlayerLayer` still counts as video to the display; hiding it is what lets the gate hold its own rate.
    func holdForGate() {
        isHeldForGate = true
        poster.alpha = 1
        playerView.isHidden = true
    }

    func releaseForGate() {
        isHeldForGate = false
        playerView.isHidden = false
        guard poster.image != nil, playerView.playerLayer.isReadyForDisplay else { return }
        UIView.animate(withDuration: 0.12) { self.poster.alpha = 0 }
    }

    func setProgress(_ value: Double, current: TimeInterval? = nil, duration newDuration: TimeInterval? = nil) {
        guard !scrubbing else { return }
        if let newDuration, newDuration.isFinite, newDuration > 0 {
            duration = newDuration
        }
        applyProgress(value, current: current)
    }

    /// Shows the spinner while the clip plays through a stall, and takes it away once data is flowing again.
    func setBuffering(_ buffering: Bool) {
        stalled = buffering
        applySpinner()
    }

    /// Whether the page belongs to the Clips room, where the chrome hides on a timer even on a card
    /// so the picture can have the whole window.
    var isRoom = false

    /// Fades the feed's own chrome away, or brings it back, and tells the room so its bar can do the
    /// same. The feed's top bar is not part of this.
    func setChromeVisible(_ visible: Bool, animated: Bool) {
        chromeVisible = visible
        chromeHideTimer?.invalidate()
        chromeHideTimer = nil
        applyChromeVisibility(visible, animated: animated)
        if visible { scheduleChromeHideIfAllowed() }
        delegate?.clipCell(self, didChangeChrome: visible)
    }

    /// Brings the chrome back for a while, the way a tap on the video does, and arms the timer that hides it again.
    /// A carousel card keeps its title and progress on screen.
    func showChromeTemporarily() {
        allowsAutoHide = !isCard || isRoom
        setChromeVisible(true, animated: true)
    }

    func showPaused(_ paused: Bool, animated: Bool) {
        self.paused = paused
        let change = { self.pauseGlyph.alpha = paused ? 1 : 0 }
        if animated, !Motion.reduced {
            pauseGlyph.transform = paused ? CGAffineTransform(scaleX: 1.3, y: 1.3) : .identity
            UIView.animate(withDuration: 0.18) {
                change()
                self.pauseGlyph.transform = .identity
            }
        } else {
            change()
        }
        accessibilityTraits = paused ? [.startsMediaSession] : [.startsMediaSession, .updatesFrequently]
        applySpinner()
        if paused {
            setChromeVisible(true, animated: animated)
        } else {
            scheduleChromeHideIfAllowed()
        }
    }

    func showError(_ visible: Bool) {
        errorVisible = visible
        errorCard.isHidden = !visible
        infoStack.isHidden = visible
        applyRailVisibility()
        applySpinner()
    }

    override func accessibilityActivate() -> Bool {
        delegate?.clipCellDidTogglePlayback(self)
        return true
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        delegate?.clipCell(self, scrollBy: direction) ?? false
    }

    private func showReady(_ ready: Bool) {
        if ready { applySpinner() }
        let alpha: CGFloat = ready && !isHeldForGate ? 0 : 1
        UIView.animate(withDuration: ready ? 0.15 : 0) {
            self.poster.alpha = alpha
        }
    }

    private func applySpinner() {
        if stalled, !paused, !errorVisible {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
    }

    private func applyChromeVisibility(_ visible: Bool, animated: Bool) {
        infoStack.isUserInteractionEnabled = visible
        rail.isUserInteractionEnabled = visible
        let views = [infoStack, rail, progressRow, progressKnob]
        let changes = { views.forEach { $0.alpha = visible ? 1 : 0 } }
        if animated, !Motion.reduced {
            UIView.animate(withDuration: 0.2, animations: changes)
        } else {
            changes()
        }
    }

    private func scheduleChromeHideIfAllowed() {
        chromeHideTimer?.invalidate()
        chromeHideTimer = nil
        guard allowsAutoHide, !isCard || isRoom, let delay = autoHideDelay, chromeVisible, !paused, !scrubbing, !holding else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.setChromeVisible(false, animated: true) }
        }
        RunLoop.main.add(timer, forMode: .common)
        chromeHideTimer = timer
    }

    private func applyProgress(_ value: Double, current: TimeInterval? = nil) {
        fraction = min(max(value, 0), 1)
        progressFillWidth.constant = progressTrack.bounds.width * fraction
        let position = max(current ?? fraction * duration, 0)
        updateTimeLabels(position: duration > 0 ? min(position, duration) : position)
    }

    private func updateTimeLabels(position: TimeInterval) {
        let elapsed = ClipTime.string(position)
        if elapsedLabel.text != elapsed { elapsedLabel.text = elapsed }
        let length = duration > 0 ? ClipTime.string(duration) : ""
        if durationLabel.text != length { durationLabel.text = length }
        accessibilityValue = duration > 0
            ? String(localized: "\(ClipTime.string(position)) of \(ClipTime.string(duration))", comment: "VoiceOver: how far into a clip and how long it is")
            : metaLabel.text
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        progressFillWidth.constant = progressTrack.bounds.width * fraction
        guard isCard, shadowPathFor != bounds.size else { return }
        shadowPathFor = bounds.size
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Self.cardCornerRadius).cgPath
    }

    private func buildViews() {
        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        poster.contentMode = .scaleAspectFit
        playerView.playerLayer.videoGravity = .resizeAspect
        spinner.color = .white
        spinner.hidesWhenStopped = true
        pauseGlyph.tintColor = UIColor.white.withAlphaComponent(0.9)
        pauseGlyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 64, weight: .bold)
        pauseGlyph.alpha = 0
        pauseGlyph.layer.shadowColor = UIColor.black.cgColor
        pauseGlyph.layer.shadowOpacity = 0.4
        pauseGlyph.layer.shadowRadius = 12

        channelButton.addAction(UIAction { [weak self] _ in self?.openChannel() }, for: .touchUpInside)
        liveBadge.isHidden = true
        liveBadge.setContentHuggingPriority(.required, for: .horizontal)
        liveBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        let channelSpacer = UIView()
        channelSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        [channelButton, liveBadge, channelSpacer].forEach(channelRow.addArrangedSubview)
        channelRow.axis = .horizontal
        channelRow.alignment = .center
        channelRow.spacing = 8
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 3
        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = UIColor.white.withAlphaComponent(0.75)
        metaLabel.numberOfLines = 2
        [titleLabel, metaLabel].forEach {
            $0.layer.shadowColor = UIColor.black.cgColor
            $0.layer.shadowOpacity = 0.35
            $0.layer.shadowRadius = 4
            $0.layer.shadowOffset = .zero
            $0.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        [elapsedLabel, durationLabel].forEach {
            $0.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            $0.textColor = UIColor.white.withAlphaComponent(0.9)
            $0.setContentHuggingPriority(.required, for: .horizontal)
            $0.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        elapsedLabel.text = "0:00"
        durationLabel.textAlignment = .right

        progressTrack.backgroundColor = UIColor.white.withAlphaComponent(0.28)
        progressTrack.layer.cornerRadius = 2.5
        progressFill.backgroundColor = .white
        progressFill.layer.cornerRadius = 2.5
        progressKnob.backgroundColor = .white
        progressKnob.layer.cornerRadius = 6
        progressKnob.layer.borderWidth = 0.5
        progressKnob.layer.borderColor = UIColor.black.withAlphaComponent(0.5).cgColor
        progressKnob.isUserInteractionEnabled = false
        progressKnob.layer.shadowColor = UIColor.black.cgColor
        progressKnob.layer.shadowOpacity = 0.45
        progressKnob.layer.shadowRadius = 5
        progressKnob.layer.shadowOffset = .zero

        errorLabel.text = String(localized: "This clip can't be played right now.", comment: "Clip feed error")
        errorLabel.textColor = .white
        errorLabel.font = .preferredFont(forTextStyle: .body)
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 0
        var retryConfiguration = UIButton.Configuration.filled()
        retryConfiguration.title = String(localized: "Try Again", comment: "Clip feed retry button")
        retryConfiguration.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        )
        retryConfiguration.imagePadding = 8
        retryConfiguration.baseBackgroundColor = Theme.accent
        retryConfiguration.baseForegroundColor = .white
        retryConfiguration.cornerStyle = .capsule
        retryConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 24)
        retryButton.configuration = retryConfiguration
        retryButton.addTarget(self, action: #selector(retry), for: .touchUpInside)
        showError(false)

        shareButton.addAction(UIAction { [weak self] _ in
            guard let self, let clip = self.clip else { return }
            self.delegate?.clipCellDidTapShare(self, clip: clip)
        }, for: .touchUpInside)
        saveButton.addAction(UIAction { [weak self] _ in
            guard let self, let clip = self.clip else { return }
            self.delegate?.clipCellDidTapSave(self, clip: clip)
        }, for: .touchUpInside)
        moreButton.addAction(UIAction { [weak self] _ in
            guard let self, let clip = self.clip else { return }
            self.delegate?.clipCellDidTapMore(self, clip: clip)
        }, for: .touchUpInside)

        infoStack.addArrangedSubview(channelRow)
        infoStack.addArrangedSubview(titleLabel)
        infoStack.addArrangedSubview(metaLabel)
        infoStack.axis = .vertical
        infoStack.spacing = 4
        rail.addArrangedSubview(saveButton)
        rail.addArrangedSubview(shareButton)
        rail.addArrangedSubview(moreButton)
        rail.axis = .vertical
        rail.spacing = 22
        rail.alignment = .center

        timeRow.addArrangedSubview(elapsedLabel)
        timeRow.addArrangedSubview(durationLabel)
        timeRow.axis = .horizontal
        timeRow.distribution = .equalSpacing
        progressRow.addArrangedSubview(timeRow)
        progressRow.addArrangedSubview(progressTrack)
        progressRow.axis = .vertical
        progressRow.spacing = 8

        errorStack.addArrangedSubview(errorLabel)
        errorStack.addArrangedSubview(retryButton)
        errorStack.axis = .vertical
        errorStack.spacing = 18
        errorStack.alignment = .center

        errorCard.translatesAutoresizingMaskIntoConstraints = false
        errorGlass.translatesAutoresizingMaskIntoConstraints = false
        errorGlass.layer.borderWidth = 0.5
        errorGlass.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
        errorCard.addSubview(errorGlass)
        errorCard.addSubview(errorStack)
        errorStack.translatesAutoresizingMaskIntoConstraints = false

        [backdrop, backdropBlur, column].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }
        let columnContents: [UIView] = [playerView, poster, topShade, bottomShade, spinner, pauseGlyph, skipPill, holdPill, notePill, infoStack, rail, progressRow, errorCard]
        columnContents.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            column.addSubview($0)
        }
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)
        progressKnob.translatesAutoresizingMaskIntoConstraints = false
        column.addSubview(progressKnob)
        scrubArea.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scrubArea)
        progressFillWidth = progressFill.widthAnchor.constraint(equalToConstant: 0)
        skipPillLeading = skipPill.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 24)
        skipPillTrailing = skipPill.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -24)
        let errorWidth = errorCard.widthAnchor.constraint(equalToConstant: 380)
        errorWidth.priority = UILayoutPriority(749)

        let columnWidth = column.widthAnchor.constraint(equalTo: contentView.widthAnchor)
        columnWidth.priority = .required - 1
        columnMaxWidth = column.widthAnchor.constraint(lessThanOrEqualToConstant: Self.columnWidth)
        let guide = column.safeAreaLayoutGuide
        let pinned: [NSLayoutConstraint] = [backdrop, backdropBlur].flatMap { view in
            [
                view.topAnchor.constraint(equalTo: contentView.topAnchor),
                view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            ]
        } + [
            column.topAnchor.constraint(equalTo: contentView.topAnchor),
            column.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            column.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            columnWidth,
            columnMaxWidth,
        ]
        NSLayoutConstraint.activate(pinned)

        progressBottom = progressRow.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -16)
        topShadeHeight = topShade.heightAnchor.constraint(equalToConstant: Self.shadeTop)
        bottomShadeGap = bottomShade.topAnchor.constraint(equalTo: infoStack.topAnchor, constant: -Self.shadeBottom)
        let media: [NSLayoutConstraint] = [playerView, poster].flatMap { view in
            [
                view.topAnchor.constraint(equalTo: column.topAnchor),
                view.bottomAnchor.constraint(equalTo: column.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: column.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            ]
        } + [
            topShade.topAnchor.constraint(equalTo: column.topAnchor),
            topShade.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            topShade.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            topShadeHeight,
            bottomShade.bottomAnchor.constraint(equalTo: column.bottomAnchor),
            bottomShade.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            bottomShade.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            bottomShadeGap,
            spinner.centerXAnchor.constraint(equalTo: column.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: column.centerYAnchor),
            pauseGlyph.centerXAnchor.constraint(equalTo: column.centerXAnchor),
            pauseGlyph.centerYAnchor.constraint(equalTo: column.centerYAnchor),
            skipPill.centerYAnchor.constraint(equalTo: column.centerYAnchor),
            skipPillLeading,
            holdPill.centerXAnchor.constraint(equalTo: column.centerXAnchor),
            holdPill.topAnchor.constraint(equalTo: guide.topAnchor, constant: 64),
            notePill.centerXAnchor.constraint(equalTo: column.centerXAnchor),
            notePill.topAnchor.constraint(equalTo: guide.topAnchor, constant: 64),
        ]
        NSLayoutConstraint.activate(media)

        infoTrailingToRail = infoStack.trailingAnchor.constraint(equalTo: rail.leadingAnchor, constant: -16)
        infoTrailingToColumn = infoStack.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -16)
        let details: [NSLayoutConstraint] = [
            errorCard.centerYAnchor.constraint(equalTo: column.centerYAnchor),
            errorCard.centerXAnchor.constraint(equalTo: column.centerXAnchor),
            errorWidth,
            errorCard.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            errorCard.leadingAnchor.constraint(greaterThanOrEqualTo: column.leadingAnchor, constant: 24),
            errorCard.trailingAnchor.constraint(lessThanOrEqualTo: column.trailingAnchor, constant: -24),
            errorGlass.topAnchor.constraint(equalTo: errorCard.topAnchor),
            errorGlass.bottomAnchor.constraint(equalTo: errorCard.bottomAnchor),
            errorGlass.leadingAnchor.constraint(equalTo: errorCard.leadingAnchor),
            errorGlass.trailingAnchor.constraint(equalTo: errorCard.trailingAnchor),
            errorStack.topAnchor.constraint(equalTo: errorCard.topAnchor, constant: 24),
            errorStack.bottomAnchor.constraint(equalTo: errorCard.bottomAnchor, constant: -24),
            errorStack.leadingAnchor.constraint(equalTo: errorCard.leadingAnchor, constant: 24),
            errorStack.trailingAnchor.constraint(equalTo: errorCard.trailingAnchor, constant: -24),
            errorLabel.widthAnchor.constraint(equalTo: errorStack.widthAnchor),
            retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            progressRow.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 16),
            progressRow.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -16),
            progressBottom,
            progressTrack.heightAnchor.constraint(equalToConstant: 5),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            progressFillWidth,
            progressKnob.centerXAnchor.constraint(equalTo: progressFill.trailingAnchor),
            progressKnob.centerYAnchor.constraint(equalTo: progressTrack.centerYAnchor),
            progressKnob.widthAnchor.constraint(equalToConstant: 12),
            progressKnob.heightAnchor.constraint(equalToConstant: 12),
            infoStack.topAnchor.constraint(greaterThanOrEqualTo: column.topAnchor, constant: 64),
            infoStack.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 16),
            infoTrailingToRail,
            infoStack.bottomAnchor.constraint(equalTo: progressRow.topAnchor, constant: -18),
            rail.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -16),
            rail.bottomAnchor.constraint(equalTo: infoStack.bottomAnchor),
            rail.widthAnchor.constraint(equalTo: shareButton.widthAnchor),
            rail.widthAnchor.constraint(lessThanOrEqualToConstant: 96),
            shareButton.widthAnchor.constraint(equalTo: moreButton.widthAnchor),
            saveButton.widthAnchor.constraint(equalTo: shareButton.widthAnchor),
            scrubArea.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            scrubArea.trailingAnchor.constraint(equalTo: progressTrack.trailingAnchor),
            scrubArea.centerYAnchor.constraint(equalTo: progressTrack.centerYAnchor),
            scrubArea.heightAnchor.constraint(equalToConstant: 44),
        ]
        NSLayoutConstraint.activate(details)
    }

    private func buildGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdChanged(_:)))
        hold.minimumPressDuration = 0.35
        let scrub = UIPanGestureRecognizer(target: self, action: #selector(scrubbed(_:)))
        tap.require(toFail: doubleTap)
        tap.require(toFail: hold)
        doubleTap.require(toFail: hold)
        tap.require(toFail: scrub)
        doubleTap.require(toFail: scrub)
        for recognizer in [tap, doubleTap, hold, scrub] {
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesEnded = false
        }
        contentView.addGestureRecognizer(tap)
        contentView.addGestureRecognizer(doubleTap)
        contentView.addGestureRecognizer(hold)
        scrubArea.addGestureRecognizer(scrub)
    }

    @objc private func retry() {
        guard let clip = self.clip else { return }
        showError(false)
        spinner.startAnimating()
        delegate?.clipCellDidRequestRetry(self, clip: clip)
    }

    @objc private func tapped() {
        showChromeTemporarily()
        delegate?.clipCellDidTogglePlayback(self)
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        guard let clip = self.clip else { return }
        let forward = gesture.location(in: contentView).x > contentView.bounds.midX
        let seconds: TimeInterval = forward ? skipInterval : -skipInterval
        if duration > 0 {
            let target = min(max(fraction * duration + seconds, 0), duration)
            applyProgress(target / duration, current: target)
        }
        flashSkipPill(forward: forward)
        Haptics.impact(.light)
        delegate?.clipCell(self, skipBy: seconds, clip: clip)
    }

    @objc private func holdChanged(_ gesture: UILongPressGestureRecognizer) {
        guard let clip = self.clip else { return }
        switch gesture.state {
        case .began:
            guard !paused, !scrubbing, !holding, !isHoldExcluded(gesture) else { return }
            holding = true
            setChromeVisible(true, animated: true)
            showHoldPill()
            delegate?.clipCellDidBeginHold(self, clip: clip)
        case .ended, .cancelled, .failed:
            guard holding else { return }
            holding = false
            hideHoldPill()
            scheduleChromeHideIfAllowed()
            Haptics.impact(.light)
            delegate?.clipCellDidEndHold(self, clip: clip)
        default:
            break
        }
    }

    @objc private func scrubbed(_ gesture: UIPanGestureRecognizer) {
        guard let clip = self.clip, progressTrack.bounds.width > 0 else { return }
        let x = gesture.location(in: progressTrack).x
        let value = Double(x / progressTrack.bounds.width)
        switch gesture.state {
        case .began:
            scrubbing = true
            lastTickFraction = min(max(value, 0), 1)
            Haptics.prepareImpact()
            setChromeVisible(true, animated: false)
            animateTrack(expanded: true)
            applyProgress(value)
            delegate?.clipCell(self, didScrubTo: fraction, clip: clip, commit: false)
        case .changed:
            applyProgress(value)
            tickIfNeeded()
            delegate?.clipCell(self, didScrubTo: fraction, clip: clip, commit: false)
        case .ended, .cancelled, .failed:
            applyProgress(value)
            delegate?.clipCell(self, didScrubTo: fraction, clip: clip, commit: true)
            scrubbing = false
            animateTrack(expanded: false)
            scheduleChromeHideIfAllowed()
        default:
            break
        }
    }

    private func tickIfNeeded() {
        let tick = (fraction * 10).rounded(.down)
        guard tick != (lastTickFraction * 10).rounded(.down) else { return }
        lastTickFraction = fraction
        Haptics.selection()
    }

    private func isHoldExcluded(_ gesture: UILongPressGestureRecognizer) -> Bool {
        guard let view = gesture.view else { return true }
        let hit = view.hitTest(gesture.location(in: view), with: nil)
        let onRail = hit?.isDescendant(of: rail) ?? false
        let onProgress = hit?.isDescendant(of: progressRow) ?? false
        let onScrubArea = hit?.isDescendant(of: scrubArea) ?? false
        let onChannel = hit?.isDescendant(of: channelRow) ?? false
        return onRail || onProgress || onScrubArea || onChannel
    }

    private func flashSkipPill(forward: Bool) {
        skipPill.show(symbol: forward ? "arrow.right" : "arrow.left", text: ClipSpeedText.skipBadge(skipInterval))
        if forward {
            skipPillLeading.isActive = false
            skipPillTrailing.isActive = true
        } else {
            skipPillTrailing.isActive = false
            skipPillLeading.isActive = true
        }
        skipPillTask?.cancel()
        skipPill.layer.removeAllAnimations()
        skipPill.alpha = 1
        skipPillTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            UIView.animate(withDuration: 0.15) { self.skipPill.alpha = 0 }
        }
    }

    private func showHoldPill() {
        holdPill.show(symbol: "forward.fill", text: ClipSpeedText.title(holdRate))
        holdPill.layer.removeAllAnimations()
        UIView.animate(withDuration: Motion.reduced ? 0 : 0.15) { self.holdPill.alpha = 1 }
    }

    private func hideHoldPill() {
        UIView.animate(withDuration: Motion.reduced ? 0 : 0.15) { self.holdPill.alpha = 0 }
    }

    private func animateTrack(expanded: Bool) {
        UIView.animate(withDuration: Motion.reduced ? 0 : 0.15) {
            self.progressTrack.transform = expanded ? CGAffineTransform(scaleX: 1, y: 2.4) : .identity
        }
    }
}

extension ClipFeedCell: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !touch.isOnControl
    }
}
