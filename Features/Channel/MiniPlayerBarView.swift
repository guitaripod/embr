import AVKit
import UIKit
import EmbrCore

/// The compact player above chat: the channel with play and pause, ten seconds back, the AirPlay picker and a button back
/// to the video. It stands in for the video while audio plays alone, or while a TV plays the stream and the page shows
/// only chat.
@MainActor
final class MiniPlayerBarView: UIView {
    var onPlayPause: (() -> Void)?
    var onRestoreVideo: (() -> Void)?
    var onSkipBack: (() -> Void)?
    var onGoLive: (() -> Void)?
    /// The farther jumps behind a long press on the skip.
    var rewindChoices: () -> [UIMenuElement] = { [] }

    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let liveBadge = UIImageView()
    private let nameRow = UIStackView()
    private var liveBadgeFits = true
    private let playPauseButton = UIButton(type: .system)
    private let skipButton = UIButton(type: .system)
    /// Lies over the words while the listener is behind live, which then say so and lead back.
    private let liveButton = UIButton(type: .custom)
    private let row = UIStackView()
    private var routePicker: AVRoutePickerView?
    private let restoreButton = UIButton(type: .system)
    private var streamTitle = ""
    private var externalRoute: ExternalRoute?
    private var isPlaying = false
    /// How many seconds behind live what plays is; nil while it is live.
    private var behind: Double?
    /// Why nothing plays: the stream is over, or could not be reached.
    private var notice: String?

    /// Where a page about the stream opens from while its picture is not there to open it over.
    var cardSource: UIView { playPauseButton }

    init() {
        super.init(frame: .zero)
        isHidden = true
        backgroundColor = Theme.surface

        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 20
        avatarView.backgroundColor = Theme.surfaceElevated
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.tintColor = Theme.secondaryText

        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.textColor = Theme.primaryText

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = Theme.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let badgeConfig = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        liveBadge.image = UIImage(systemName: "dot.radiowaves.left.and.right", withConfiguration: badgeConfig)
        liveBadge.tintColor = Theme.liveDot
        liveBadge.contentMode = .scaleAspectFit
        liveBadge.setContentHuggingPriority(.required, for: .horizontal)
        liveBadge.isAccessibilityElement = true
        liveBadge.accessibilityLabel = String(localized: "Live")

        for part in [nameLabel, liveBadge, UIView()] { nameRow.addArrangedSubview(part) }
        nameRow.axis = .horizontal
        nameRow.spacing = 6
        nameRow.alignment = .center

        let textStack = UIStackView(arrangedSubviews: [nameRow, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.adjustsFontSizeToFitWidth = true
        nameLabel.minimumScaleFactor = 0.8
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configureButton(playPauseButton, symbol: "pause.fill", label: String(localized: "Pause"))
        playPauseButton.addAction(UIAction { [weak self] _ in
            Haptics.impact(.light)
            self?.onPlayPause?()
        }, for: .touchUpInside)
        configureButton(restoreButton, symbol: "play.rectangle.fill", label: String(localized: "Show Video"))
        restoreButton.addAction(UIAction { [weak self] _ in self?.onRestoreVideo?() }, for: .touchUpInside)

        setUpSkip()

        for part in [avatarView, textStack, skipButton, playPauseButton, restoreButton] { row.addArrangedSubview(part) }
        row.axis = .horizontal
        row.spacing = 8
        row.setCustomSpacing(12, after: avatarView)
        row.setCustomSpacing(4, after: textStack)
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 8)
        addSubview(row)
        setUpLiveButton(over: textStack)

        let separator = UIView()
        separator.backgroundColor = Theme.surfaceElevated
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
        let separatorHeight = separator.heightAnchor.constraint(equalToConstant: 1.0 / max(traitCollection.displayScale, 1))
        registerForTraitChanges([UITraitDisplayScale.self]) { (bar: MiniPlayerBarView, _) in
            separatorHeight.constant = 1.0 / max(bar.traitCollection.displayScale, 1)
        }

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 40),
            avatarView.heightAnchor.constraint(equalToConstant: 40),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separatorHeight
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        makeRoomForName()
    }

    /// The channel's name comes first: where the live mark would cut it short the mark leaves, and VoiceOver hears it
    /// from the name.
    private func makeRoomForName() {
        row.layoutIfNeeded()
        let wanted = nameLabel.intrinsicContentSize.width + liveBadge.intrinsicContentSize.width + 2 * nameRow.spacing
        let fits = wanted <= nameRow.bounds.width
        guard fits != liveBadgeFits else { return }
        liveBadgeFits = fits
        applyLiveBadge()
    }

    private func configureButton(_ button: UIButton, symbol: String, label: String) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        config.baseForegroundColor = Theme.accent
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        button.configuration = config
        button.accessibilityLabel = label
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    /// The AirPlay picker joins the bar when the bar is first shown: making one is slow, and most visits never show it.
    private func addRoutePickerIfNeeded() {
        guard routePicker == nil else { return }
        let routePicker = AVRoutePickerView()
        routePicker.tintColor = Theme.accent
        routePicker.activeTintColor = Theme.accent
        routePicker.prioritizesVideoDevices = true
        routePicker.translatesAutoresizingMaskIntoConstraints = false
        routePicker.setContentHuggingPriority(.required, for: .horizontal)
        routePicker.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.insertArrangedSubview(routePicker, at: 4)
        NSLayoutConstraint.activate([
            routePicker.widthAnchor.constraint(equalToConstant: 38),
            routePicker.heightAnchor.constraint(equalToConstant: 38)
        ])
        self.routePicker = routePicker
    }

    /// Tops `stack` while it is shown and leaves it otherwise: the page above chat, or the stream details beside chat on a
    /// foldable open like a book.
    func place(atTopOf stack: UIStackView, shown: Bool) {
        guard shown else {
            isHidden = true
            removeFromSuperview()
            return
        }
        addRoutePickerIfNeeded()
        if superview !== stack {
            stack.insertArrangedSubview(self, at: 0)
        }
        isHidden = false
    }

    func configure(name: String, title: String) {
        nameLabel.text = name
        setNeedsLayout()
        streamTitle = title
        applySubtitle()
    }

    /// While a TV plays the stream the bar says which one, in the accent color, in place of the stream title.
    func setExternalRoute(_ route: ExternalRoute?) {
        guard route != externalRoute else { return }
        externalRoute = route
        applySubtitle()
    }

    private func setUpSkip() {
        configureButton(skipButton, symbol: "gobackward.10", label: String(localized: "Skip Back 10 Seconds"))
        skipButton.accessibilityIdentifier = "mini.back"
        skipButton.isHidden = true
        skipButton.addAction(UIAction { [weak self] _ in
            if !Motion.reduced { self?.skipButton.imageView?.addSymbolEffect(.bounce) }
            self?.onSkipBack?()
        }, for: .touchUpInside)
        skipButton.menu = UIMenu(title: String(localized: "Go Back"), children: [UIDeferredMenuElement.uncached { [weak self] show in
            show(self?.rewindChoices() ?? [])
        }])
    }

    private func setUpLiveButton(over words: UIView) {
        liveButton.accessibilityLabel = String(localized: "Go to live")
        liveButton.accessibilityIdentifier = "mini.live"
        liveButton.isHidden = true
        liveButton.addAction(UIAction { [weak self] _ in self?.onGoLive?() }, for: .touchUpInside)
        liveButton.configurationUpdateHandler = { [weak words] button in words?.alpha = button.isHighlighted ? 0.5 : 1 }
        liveButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(liveButton)
        NSLayoutConstraint.activate([
            liveButton.topAnchor.constraint(equalTo: topAnchor),
            liveButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            liveButton.leadingAnchor.constraint(equalTo: words.leadingAnchor),
            liveButton.trailingAnchor.constraint(equalTo: words.trailingAnchor),
        ])
    }

    /// Going back in what is heard: the skip once there is something to go back in, and behind live how far, with the way
    /// back.
    func setRewind(_ display: RewindDisplay?) {
        let canGoBack = (display?.furthest ?? 0) >= RewindControls.least, behind = display?.behind?.rounded()
        if skipButton.isHidden == canGoBack {
            skipButton.isHidden = !canGoBack
            setNeedsLayout()
        }
        guard behind != self.behind else { return }
        self.behind = behind
        applySubtitle()
        applyLiveBadge()
    }

    /// Says why nothing plays in place of the stream's title.
    func setNotice(_ notice: String?) {
        guard notice != self.notice else { return }
        self.notice = notice
        applySubtitle()
        applyLiveBadge()
    }

    private func applySubtitle() {
        liveButton.isHidden = behind == nil || externalRoute != nil || notice != nil
        liveButton.accessibilityValue = behind.map(RewindControls.spoken)
        subtitleLabel.isAccessibilityElement = liveButton.isHidden
        if let externalRoute, notice == nil {
            subtitleLabel.attributedText = line(externalRoute.playingOnText, after: "airplay.video")
            subtitleLabel.accessibilityLabel = externalRoute.playingOnText
        } else if let behind, notice == nil {
            let font = UIFont.monospacedDigitSystemFont(ofSize: subtitleLabel.font.pointSize, weight: .regular)
            let place = NSMutableAttributedString(string: VideoOverlayView.timeBehind(behind) + "   ", attributes: [.font: font, .foregroundColor: Theme.secondaryText])
            place.append(line(String(localized: "LIVE"), after: "forward.end.fill"))
            subtitleLabel.attributedText = place
        } else {
            subtitleLabel.attributedText = nil
            subtitleLabel.text = notice ?? streamTitle
            subtitleLabel.textColor = Theme.secondaryText
            subtitleLabel.accessibilityLabel = nil
        }
    }

    /// Words in the accent color with a symbol before them.
    private func line(_ text: String, after symbol: String) -> NSAttributedString {
        let line = NSMutableAttributedString()
        if let glyph = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: subtitleLabel.font)) {
            line.append(NSAttributedString(attachment: NSTextAttachment(image: glyph)))
            line.append(NSAttributedString(string: " "))
        }
        line.append(NSAttributedString(string: text))
        line.addAttribute(.foregroundColor, value: Theme.accent, range: NSRange(location: 0, length: line.length))
        return line
    }

    func setAvatar(_ image: UIImage?) {
        guard let image else { return }
        avatarView.image = image
    }

    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        var config = playPauseButton.configuration ?? .plain()
        config.image = UIImage(
            systemName: playing ? "pause.fill" : "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        )
        playPauseButton.configuration = config
        playPauseButton.accessibilityLabel = playing ? String(localized: "Pause") : String(localized: "Play")
        applyLiveBadge()
    }

    private func applyLiveBadge() {
        let isLive = behind == nil && notice == nil
        liveBadge.isHidden = !isLive || !liveBadgeFits
        nameLabel.accessibilityValue = isLive && !liveBadgeFits ? liveBadge.accessibilityLabel : nil
        if isPlaying, behind == nil, !Motion.reduced {
            liveBadge.addSymbolEffect(.variableColor.iterative, options: .repeating)
        } else {
            liveBadge.removeAllSymbolEffects()
        }
    }
}
