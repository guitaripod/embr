import Combine
import UIKit
import EmbrCore

@MainActor
final class StreamInfoView: UIView {
    var onTapGame: (() -> Void)?
    /// Told when the live line (the pill, viewers and uptime) is tapped, to show who is in chat.
    var onTapViewers: (() -> Void)? {
        didSet { updateViewersAccessibility() }
    }

    /// Told when the share button at the end of the strip is tapped, with the button for a wide window to point at.
    var onShare: ((UIView) -> Void)?

    private enum State: Equatable { case loading, live, offline }

    private struct LiveSnapshot: Equatable {
        var title: String
        var gameName: String
        var tags: [String]
        var isMature: Bool
        var viewerCount: Int
        var startedAt: Date?
    }

    private let titleControl = TitleControl()
    private let titleLabel = UILabel()
    private let disclosure = UIImageView()
    private let gameButton = UIButton(type: .system)
    private let metaRow = UIStackView()

    private let liveDot = UIImageView()

    private let viewersIcon = UIImageView()
    private let viewersLabel = UILabel()
    private let viewersStack = UIStackView()
    private lazy var chattersButton = ChattersButton(stat: viewersStack)
    private var facesFeed: AnyCancellable?

    private let uptimeIcon = UIImageView()
    private let uptimeLabel = UILabel()
    private let uptimeStack = UIStackView()

    private let shareButton = UIButton(configuration: .plain())
    private let statusLabel = UILabel()
    private let matureBadge = UILabel()
    private let tagChips = UIStackView()

    private var state: State = .loading
    private var channelName = ""
    private(set) var startedAt: Date?
    private var viewerCount = 0
    private var uptimeTimer: Timer?
    private(set) var liveMarkMoves = false
    private var lastSnapshot: LiveSnapshot?
    private var fittedWidth: CGFloat = 0
    private var isExpanded = false

    /// A compact strip is one line, title and viewers, until it is tapped open; a roomy one shows everything.
    var isCompact = false {
        didSet {
            guard isCompact != oldValue else { return }
            applyDisclosure()
        }
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = Theme.background

        titleLabel.font = .preferredFont(forTextStyle: .subheadline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        disclosure.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold))
        disclosure.tintColor = Theme.secondaryText
        disclosure.contentMode = .scaleAspectFit
        disclosure.setContentHuggingPriority(.required, for: .horizontal)
        disclosure.setContentCompressionResistancePriority(.required, for: .horizontal)

        var gameConfig = UIButton.Configuration.tinted()
        gameConfig.image = UIImage(systemName: "gamecontroller.fill")
        gameConfig.imagePadding = 5
        gameConfig.cornerStyle = .capsule
        gameConfig.baseForegroundColor = Theme.accent
        gameConfig.buttonSize = .mini
        gameConfig.titleLineBreakMode = .byTruncatingTail
        gameButton.configuration = gameConfig
        gameButton.contentHorizontalAlignment = .leading
        gameButton.addAction(UIAction { [weak self] _ in self?.onTapGame?() }, for: .touchUpInside)
        gameButton.setContentHuggingPriority(.required, for: .horizontal)
        gameButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        gameButton.titleLabel?.adjustsFontForContentSizeCategory = true

        configureLiveDot()
        configureStat(viewersStack, icon: viewersIcon, label: viewersLabel, symbol: "eye.fill")
        configureStat(uptimeStack, icon: uptimeIcon, label: uptimeLabel, symbol: "clock.fill")

        statusLabel.font = .preferredFont(forTextStyle: .caption1)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = Theme.secondaryText
        statusLabel.textAlignment = .right
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel.isHidden = true

        configureMatureBadge()

        let titleStack = UIStackView(arrangedSubviews: [liveDot, titleLabel, matureBadge, disclosure])
        titleStack.axis = .horizontal
        titleStack.spacing = 6
        titleStack.alignment = .center
        titleStack.isUserInteractionEnabled = false
        titleControl.embed(titleStack)
        titleControl.addAction(UIAction { [weak self] _ in self?.toggleExpanded() }, for: .touchUpInside)

        chattersButton.addAction(UIAction { [weak self] _ in self?.onTapViewers?() }, for: .touchUpInside)
        let topRow = UIStackView(arrangedSubviews: [titleControl, chattersButton, statusLabel, shareButton])
        topRow.axis = .horizontal
        topRow.spacing = 10
        topRow.alignment = .center
        configureShareButton()
        topRow.setCustomSpacing(4, after: chattersButton)
        topRow.setCustomSpacing(4, after: statusLabel)

        tagChips.axis = .horizontal
        tagChips.spacing = 6
        tagChips.alignment = .center
        tagChips.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tagChips.clipsToBounds = true

        let metaSpacer = UIView()
        metaSpacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        metaSpacer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)
        uptimeStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        [gameButton, tagChips, metaSpacer, uptimeStack].forEach(metaRow.addArrangedSubview)
        metaRow.axis = .horizontal
        metaRow.spacing = 6
        metaRow.alignment = .center
        metaRow.setCustomSpacing(8, after: gameButton)

        let stack = UIStackView(arrangedSubviews: [topRow, metaRow])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        titleControl.isAccessibilityElement = true
        titleLabel.isAccessibilityElement = false
        viewersStack.isAccessibilityElement = false
        chattersButton.isAccessibilityElement = false
        uptimeStack.isAccessibilityElement = false
        liveDot.isAccessibilityElement = false
        applyDisclosure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != fittedWidth {
            fittedWidth = bounds.width
            tagChips.arrangedSubviews.forEach { $0.isHidden = false }
            rewrapTitle()
            super.layoutSubviews()
        }
        dropClippedTags()
    }

    /// A title on two lines is only as wide as the longer of them and never finds out that its strip has grown, so it is
    /// measured on one line first.
    private func rewrapTitle() {
        let lines = titleLabel.numberOfLines
        guard lines > 1 else { return }
        titleLabel.numberOfLines = 1
        titleControl.layoutIfNeeded()
        titleLabel.numberOfLines = lines
    }

    /// A tag that would be cut short says nothing, so tags leave the line from the end until every one left fits whole.
    private func dropClippedTags() {
        guard !metaRow.isHidden else { return }
        while tagChips.arrangedSubviews.contains(where: { !$0.isHidden && Self.isClipped($0) }),
              let last = tagChips.arrangedSubviews.last(where: { !$0.isHidden }) {
            last.isHidden = true
            metaRow.layoutIfNeeded()
        }
    }

    private static func isClipped(_ chip: UIView) -> Bool {
        chip.bounds.width + 0.5 < chip.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
    }

    isolated deinit { uptimeTimer?.invalidate() }

    /// A quiet symbol as tall as the line it ends, so the strip stays one line high.
    private func configureShareButton() {
        shareButton.configuration?.image = UIImage(systemName: "square.and.arrow.up")
        shareButton.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        shareButton.configuration?.baseForegroundColor = Theme.secondaryText
        shareButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
        shareButton.accessibilityLabel = String(localized: "Share", comment: "Clip feed button")
        shareButton.accessibilityIdentifier = "channel.share"
        shareButton.setContentHuggingPriority(.required, for: .horizontal)
        shareButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        shareButton.addAction(UIAction { [weak self] _ in self.map { $0.onShare?($0.shareButton) } }, for: .touchUpInside)
    }

    private func configureLiveDot() {
        liveDot.image = UIImage(systemName: "circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .black))
        liveDot.tintColor = Theme.liveDot
        liveDot.contentMode = .scaleAspectFit
        liveDot.setContentHuggingPriority(.required, for: .horizontal)
        liveDot.setContentCompressionResistancePriority(.required, for: .horizontal)
        liveDot.isHidden = true
    }

    /// Opens or closes the details line on a compact strip; every channel starts with it closed.
    private func toggleExpanded() {
        guard isCompact else { return }
        setExpanded(!isExpanded, animated: true)
    }

    func setExpanded(_ expanded: Bool, animated: Bool) {
        isExpanded = expanded
        Haptics.selection()
        guard animated, !Motion.reduced, window != nil else {
            applyDisclosure()
            return
        }
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.applyDisclosure()
            self.window?.layoutIfNeeded()
        }
    }

    /// A compact, closed strip is the title on one line beside the viewers; open or roomy, the title
    /// takes up to three lines and the category, tags and uptime show beneath it.
    private func applyDisclosure() {
        let open = !isCompact || isExpanded
        titleLabel.numberOfLines = open ? 3 : 1
        disclosure.isHidden = !isCompact
        disclosure.transform = isExpanded ? CGAffineTransform(rotationAngle: .pi) : .identity
        titleControl.isEnabled = isCompact
        titleControl.accessibilityTraits = isCompact ? .button : .staticText
        titleControl.accessibilityValue = isCompact ? (isExpanded ? String(localized: "Details shown") : String(localized: "Details hidden")) : nil
        titleControl.accessibilityHint = isCompact ? String(localized: "Shows or hides the category, tags and uptime") : nil
        updateMetaRow()
    }

    private func configureStat(_ stack: UIStackView, icon: UIImageView, label: UILabel, symbol: String) {
        icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        icon.tintColor = Theme.secondaryText
        icon.contentMode = .scaleAspectFit
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = Theme.secondaryText
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(label)
        stack.axis = .horizontal
        stack.spacing = 4
        stack.alignment = .center
        icon.keepOwnWidth()
    }

    /// Shows this chat's top talkers on the viewer count, at most every 2.5 seconds so the line stays calm.
    func follow(_ presence: ChatPresence) {
        facesFeed = presence.changes
            .prepend(())
            .throttle(for: .seconds(2.5), scheduler: RunLoop.main, latest: true)
            .sink { [weak self, weak presence] in
                guard let self, let presence else { return }
                self.chattersButton.show(ChatterFace.top(in: presence.roster) { SupporterDirectory.shared.look(for: $0)?.color })
            }
    }

    private func updateViewersAccessibility() {
        chattersButton.isAccessibilityElement = onTapViewers != nil
        chattersButton.accessibilityTraits = .button
        chattersButton.accessibilityLabel = String(localized: "\(viewerCount) viewers")
        chattersButton.accessibilityHint = String(localized: "Shows who is in chat")
    }

    private func configureMatureBadge() {
        matureBadge.text = "18+"
        matureBadge.font = .systemFont(ofSize: 10, weight: .heavy)
        matureBadge.textColor = .white
        matureBadge.backgroundColor = Theme.slowMode
        matureBadge.textAlignment = .center
        matureBadge.layer.cornerRadius = 5
        matureBadge.layer.cornerCurve = .continuous
        matureBadge.layer.masksToBounds = true
        matureBadge.setContentHuggingPriority(.required, for: .horizontal)
        matureBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        matureBadge.isHidden = true
        matureBadge.accessibilityLabel = String(localized: "Mature content")
        NSLayoutConstraint.activate([
            matureBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 30),
            matureBadge.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    func configure(channel: ChannelInfo) {
        isExpanded = false
        applyDisclosure()
        channelName = channel.broadcasterName
        lastSnapshot = nil
        stopUptimeTicking()
        transition {
            self.titleLabel.text = channel.title.isEmpty ? channel.broadcasterName : channel.title
            self.setGame(channel.gameName)
            self.gameButton.isUserInteractionEnabled = false
            self.setTags(channel.tags)
            self.matureBadge.isHidden = true
            self.applyState(.loading)
        }
        updateAccessibility(category: channel.gameName)
    }

    func configure(stream: LiveStream) {
        let snapshot = LiveSnapshot(
            title: stream.title,
            gameName: stream.gameName,
            tags: stream.tags,
            isMature: stream.isMature,
            viewerCount: stream.viewerCount,
            startedAt: stream.startedAt
        )
        if state == .live, lastSnapshot == snapshot { return }
        let wasLive = state == .live
        lastSnapshot = snapshot
        channelName = stream.userName
        startedAt = stream.startedAt
        viewerCount = stream.viewerCount
        updateViewersAccessibility()
        let apply = {
            self.titleLabel.text = stream.title
            self.setGame(stream.gameName)
            self.gameButton.isUserInteractionEnabled = !stream.gameName.isEmpty
            self.setTags(stream.tags)
            self.matureBadge.isHidden = !stream.isMature
            self.viewersLabel.text = ShortNumber.text(stream.viewerCount)
            self.applyState(.live)
        }
        if wasLive { apply() } else { transition(apply) }
        updateUptime()
        startUptimeTicking()
        updateAccessibility(category: stream.gameName)
    }

    func setOffline() {
        guard state != .offline else { return }
        stopUptimeTicking()
        lastSnapshot = nil
        let announce = state == .live
        transition {
            self.statusLabel.text = String(localized: "Offline")
            self.applyState(.offline)
        }
        titleControl.accessibilityLabel = String(localized: "\(channelName), offline")
        if announce {
            UIAccessibility.post(notification: .announcement, argument: String(localized: "\(channelName) went offline"))
        }
    }

    private func applyState(_ new: State) {
        state = new
        updateLiveMark()
        let live = new == .live
        liveDot.isHidden = !live
        chattersButton.isHidden = !live
        uptimeStack.isHidden = !live
        updateMetaRow()
        statusLabel.isHidden = new != .offline
        if new == .offline {
            matureBadge.isHidden = true
            setTags([])
            gameButton.isUserInteractionEnabled = false
        }
    }

    override var isHidden: Bool {
        didSet { updateLiveMark() }
    }

    /// The live mark pulses only while the details are shown: a symbol goes on drawing itself at every refresh of the screen
    /// in a hidden view too, for as long as a stream is watched in full screen.
    private func updateLiveMark() {
        let moves = state == .live && !isHidden && !Motion.reduced
        guard moves != liveMarkMoves else { return }
        liveMarkMoves = moves
        if moves {
            liveDot.addSymbolEffect(.pulse, options: .repeating)
        } else {
            liveDot.removeAllSymbolEffects()
        }
    }

    private func transition(_ changes: @escaping () -> Void) {
        UIView.transition(with: self, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction], animations: changes)
    }

    private func setGame(_ name: String) {
        gameButton.isHidden = name.isEmpty
        gameButton.configuration?.title = name
        updateMetaRow()
    }

    /// Chips keep their own width; a trailing spacer takes the rest of the row so a single tag
    /// is not stretched across it.
    private func setTags(_ tags: [String]) {
        tagChips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for tag in tags.prefix(2) {
            let chip = makeChip(tag)
            chip.setContentHuggingPriority(.required, for: .horizontal)
            tagChips.addArrangedSubview(chip)
        }
        tagChips.isHidden = tagChips.arrangedSubviews.isEmpty
        fittedWidth = 0
        setNeedsLayout()
        updateMetaRow()
    }

    /// The details line carries the category, tags and uptime, so it shows while the strip is open
    /// and one of them has something to say.
    private func updateMetaRow() {
        let open = !isCompact || isExpanded
        let empty = gameButton.isHidden && tagChips.isHidden && uptimeStack.isHidden
        let hidden = !open || empty
        if metaRow.isHidden != hidden { metaRow.isHidden = hidden }
        metaRow.alpha = hidden ? 0 : 1
    }

    private func makeChip(_ text: String) -> UIView {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = Theme.secondaryText
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(UILayoutPriority(249), for: .horizontal)
        let chip = UIView()
        chip.backgroundColor = Theme.surface
        chip.layer.cornerRadius = 9
        chip.layer.cornerCurve = .continuous
        label.translatesAutoresizingMaskIntoConstraints = false
        chip.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: chip.topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: chip.bottomAnchor, constant: -3),
            label.leadingAnchor.constraint(equalTo: chip.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: chip.trailingAnchor, constant: -8)
        ])
        return chip
    }

    private func startUptimeTicking() {
        guard uptimeTimer == nil else { return }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateUptime() }
        }
        RunLoop.main.add(timer, forMode: .common)
        uptimeTimer = timer
    }

    private func stopUptimeTicking() {
        uptimeTimer?.invalidate()
        uptimeTimer = nil
    }

    private func updateUptime() {
        guard state == .live, let startedAt else { return }
        if let text = Self.uptime(startedAt) {
            uptimeLabel.text = text
            uptimeStack.isHidden = false
        } else {
            uptimeStack.isHidden = true
        }
        updateMetaRow()
        updateAccessibility(category: gameButton.configuration?.title ?? "")
    }

    private func updateAccessibility(category: String) {
        var parts = [channelName]
        switch state {
        case .loading: parts.append(String(localized: "loading"))
        case .offline: parts.append(String(localized: "offline"))
        case .live:
            parts.append(String(localized: "live"))
            if !category.isEmpty { parts.append(category) }
            parts.append(String(localized: "\(viewerCount) viewers"))
            if let startedAt, let up = Self.uptime(startedAt) { parts.append(String(localized: "up \(up)")) }
        }
        parts.insert(titleLabel.text ?? "", at: 1)
        titleControl.accessibilityLabel = parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private static func uptime(_ start: Date) -> String? {
        let elapsed = Date().timeIntervalSince(start)
        guard elapsed > 0 else { return nil }
        let hours = Int(elapsed) / 3600
        let minutes = (Int(elapsed) % 3600) / 60
        return hours > 0 ? String(localized: "\(hours)h \(minutes)m") : String(localized: "\(minutes)m")
    }
}

/// The strip's title line as one control: tapping it opens or closes the details on a phone.
@MainActor
private final class TitleControl: UIControl {
    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1 }
    }

    func embed(_ content: UIView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 28)
        ])
    }
}
