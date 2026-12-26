import MidgarCore
import UIKit

/// The composer's send button: a filled accent circle with an arrow once there is something to send, a quiet gray
/// one before, and the seconds left inside a draining ring while slow mode holds the next message. A message going
/// out launches the arrow up through the top of the circle; a spinner follows only if the message is slow to land.
@MainActor
final class SendButton: UIButton {
    enum Mode: Equatable {
        case empty
        case ready
        case sending
        case cooldown(Int)
    }

    private(set) var mode: Mode = .empty
    private let circle = UIView()
    private let arrow = UIImageView()
    private let countdown = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let ring = CAShapeLayer()
    private var launching = false
    private var arrowAway = false
    private var spinnerDelay: DispatchWorkItem?
    private static let ringWidth: CGFloat = 2.5
    private static let launchTravel = ChatMetrics.sendDiameter * 0.72
    /// When slow mode lets the next message go and how long the whole wait was, which the ring drains toward.
    var cooldownWindow: (ends: Date, total: TimeInterval)? {
        didSet {
            if cooldownWindow == nil { stopCooldownRing() } else { refreshCooldownRing() }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        circle.isUserInteractionEnabled = false
        circle.layer.cornerRadius = ChatMetrics.sendDiameter / 2
        circle.layer.cornerCurve = .circular
        circle.clipsToBounds = true
        circle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(circle)
        arrow.image = UIImage(systemName: "arrow.up")
        arrow.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
        arrow.contentMode = .center
        arrow.translatesAutoresizingMaskIntoConstraints = false
        circle.addSubview(arrow)
        countdown.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        countdown.textAlignment = .center
        countdown.textColor = Theme.secondaryText
        countdown.translatesAutoresizingMaskIntoConstraints = false
        circle.addSubview(countdown)
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        circle.addSubview(spinner)
        ring.fillColor = UIColor.clear.cgColor
        ring.lineWidth = Self.ringWidth
        ring.lineCap = .round
        ring.strokeEnd = 0
        ring.isHidden = true
        circle.layer.addSublayer(ring)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: ChatMetrics.field),
            heightAnchor.constraint(equalToConstant: ChatMetrics.field),
            circle.centerXAnchor.constraint(equalTo: centerXAnchor),
            circle.centerYAnchor.constraint(equalTo: centerYAnchor),
            circle.widthAnchor.constraint(equalToConstant: ChatMetrics.sendDiameter),
            circle.heightAnchor.constraint(equalToConstant: ChatMetrics.sendDiameter),
            arrow.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            arrow.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            countdown.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            countdown.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: circle.centerYAnchor)
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        largeContentImage = UIImage(systemName: "arrow.up.circle.fill")
        showsLargeContentViewer = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self, SupporterThemeTrait.self]) { (button: SendButton, _) in
            button.ring.strokeColor = Theme.roomAccent.resolvedColor(with: button.traitCollection).cgColor
        }
        apply(.empty, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = Self.ringWidth / 2 + 1.5
        let box = circle.bounds.insetBy(dx: inset, dy: inset)
        guard ring.frame != circle.bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = circle.bounds
        ring.path = UIBezierPath(
            arcCenter: CGPoint(x: box.midX, y: box.midY), radius: box.width / 2,
            startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true
        ).cgPath
        ring.strokeColor = Theme.roomAccent.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }

    func setMode(_ next: Mode) {
        guard next != mode else { return }
        let popsIn = mode == .empty && next == .ready
        apply(next, animated: window != nil)
        if popsIn, !Motion.reduced { spring(from: 0.72) }
    }

    /// The arrow leaves upward through the top of the circle as the message goes, and the circle holds its color
    /// while the message travels; a quick one never shows a spinner, a slow one shows it after a beat. The arrow
    /// rises back in from below once there is something to send again.
    func launch() {
        guard window != nil, !Motion.reduced, !launching else { return }
        launching = true
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseIn, .allowUserInteraction, .beginFromCurrentState]) {
            self.arrow.transform = CGAffineTransform(translationX: 0, y: -Self.launchTravel)
            self.arrow.alpha = 0
        } completion: { _ in
            self.launching = false
            self.arrowAway = true
            self.bringArrowBack()
        }
    }

    private func bringArrowBack() {
        guard arrowAway, !launching, arrowShows(mode) else { return }
        arrowAway = false
        arrow.transform = CGAffineTransform(translationX: 0, y: Self.launchTravel * 0.6)
        arrow.alpha = 0
        guard window != nil, !Motion.reduced else {
            arrow.transform = .identity
            arrow.alpha = 1
            return
        }
        UIView.animate(springDuration: 0.36, bounce: 0.2, initialSpringVelocity: 0, delay: 0.02, options: [.allowUserInteraction]) {
            self.arrow.transform = .identity
            self.arrow.alpha = 1
        }
    }

    /// Slow mode's ring drains from what is left of the wait to nothing, in step with the clock, so the circle says
    /// how close the next message is at a glance. It starts whenever the button enters the wait and is not draining.
    private func refreshCooldownRing() {
        guard case .cooldown = mode, let window = cooldownWindow, ring.animation(forKey: "drain") == nil else { return }
        let remaining = window.ends.timeIntervalSinceNow
        guard window.total > 0, remaining > 0 else { return }
        let start = max(0, min(1, remaining / window.total))
        ring.isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = Motion.reduced ? start : 0
        CATransaction.commit()
        guard !Motion.reduced else { return }
        let drain = CABasicAnimation(keyPath: "strokeEnd")
        drain.preferredFrameRateRange = MidgarFrameRate.ambient.range()
        drain.fromValue = start
        drain.toValue = 0
        drain.duration = remaining
        drain.timingFunction = CAMediaTimingFunction(name: .linear)
        ring.add(drain, forKey: "drain")
    }

    private func stopCooldownRing() {
        ring.removeAnimation(forKey: "drain")
        ring.isHidden = true
    }

    private func arrowShows(_ mode: Mode) -> Bool {
        mode == .ready || mode == .empty
    }

    private func apply(_ next: Mode, animated: Bool) {
        mode = next
        isEnabled = next == .ready
        let filled = next == .ready || next == .sending
        let changes = {
            self.circle.backgroundColor = filled ? Theme.roomAccent : .tertiarySystemFill
            self.arrow.tintColor = filled ? Theme.onRoomAccent : .tertiaryLabel
            if !self.launching, !self.arrowAway { self.arrow.alpha = self.arrowShows(next) ? 1 : 0 }
            self.countdown.alpha = { if case .cooldown = next { return 1 } else { return 0 } }()
        }
        if case .cooldown(let seconds) = next { countdown.text = "\(seconds)" } else { stopCooldownRing() }
        spinner.color = Theme.onRoomAccent
        holdSpinner(next == .sending)
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
        } else {
            changes()
        }
        refreshCooldownRing()
        bringArrowBack()
        switch next {
        case .empty, .ready: accessibilityLabel = String(localized: "Send")
        case .sending: accessibilityLabel = String(localized: "Sending")
        case .cooldown(let seconds): accessibilityLabel = String(localized: "Slow mode, \(seconds) seconds")
        }
        largeContentTitle = accessibilityLabel
    }

    /// The spinner waits a beat before it shows, so a message that lands at once never flashes one.
    private func holdSpinner(_ sending: Bool) {
        spinnerDelay?.cancel()
        spinnerDelay = nil
        guard sending else {
            spinner.stopAnimating()
            return
        }
        let show = DispatchWorkItem { [weak self] in
            guard let self, self.mode == .sending else { return }
            self.spinner.startAnimating()
        }
        spinnerDelay = show
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: show)
    }

    private func spring(from scale: CGFloat) {
        circle.transform = CGAffineTransform(scaleX: scale, y: scale)
        UIView.animate(springDuration: 0.4, bounce: 0.42, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.circle.transform = .identity
        }
    }

    /// A press sinks the circle and a release springs it back, even when the press just sent the message and the
    /// button is no longer enabled.
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue, !Motion.reduced, isEnabled || !isHighlighted else { return }
            let pressed = isHighlighted
            UIView.animate(
                springDuration: pressed ? 0.14 : 0.34, bounce: pressed ? 0 : 0.4, initialSpringVelocity: 0, delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.circle.transform = pressed ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
            }
        }
    }
}

/// The emote button inside the composer field: a smiley that turns into a keyboard while the emote keyboard is up.
@MainActor
final class EmoteToggleButton: UIButton {
    private let icon = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
        icon.tintColor = Theme.secondaryText
        icon.contentMode = .center
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        showsLargeContentViewer = true
        setShowsKeyboard(false, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setShowsKeyboard(_ showsKeyboard: Bool, animated: Bool) {
        let image = UIImage(systemName: showsKeyboard ? "keyboard" : "face.smiling")
        if let image {
            if animated, !Motion.reduced {
                icon.setSymbolImage(image, contentTransition: .replace.downUp)
            } else {
                icon.image = image
            }
        }
        icon.tintColor = showsKeyboard ? Theme.roomAccent : Theme.secondaryText
        accessibilityLabel = showsKeyboard ? String(localized: "Keyboard") : String(localized: "Emotes")
        largeContentTitle = accessibilityLabel
        largeContentImage = image
    }

    override var isHighlighted: Bool {
        didSet { icon.alpha = isHighlighted ? 0.5 : 1 }
    }
}

/// The strip above the composer while replying: an accent bar, who the reply goes to and what they said, and a
/// button to stop replying.
@MainActor
final class ReplyComposerBar: UIView {
    var onCancel: (() -> Void)?
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private let row = UIStackView()

    /// Lines the strip's accent bar up with the composer's text, which sits further in when the composer floats.
    func setLeadingInset(_ inset: CGFloat) {
        row.directionalLayoutMargins.leading = inset
    }

    init() {
        super.init(frame: .zero)
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(displayName: String, text: String) {
        titleLabel.text = String(localized: "Replying to \(displayName)")
        bodyLabel.text = text
        accessibilityLabel = String(localized: "Replying to \(displayName): \(text)")
    }

    private func setUp() {
        let bar = UIView()
        bar.backgroundColor = Theme.roomAccent
        bar.layer.cornerRadius = 1.5
        bar.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.roomAccent
        bodyLabel.font = .preferredFont(forTextStyle: .footnote)
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textColor = Theme.secondaryText
        bodyLabel.numberOfLines = 1

        let labels = UIStackView(arrangedSubviews: [titleLabel, bodyLabel])
        labels.axis = .vertical
        labels.spacing = 1

        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
        config.baseForegroundColor = .tertiaryLabel
        config.contentInsets = .zero
        cancelButton.configuration = config
        cancelButton.accessibilityLabel = String(localized: "Cancel Reply")
        cancelButton.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onCancel?()
        }, for: .touchUpInside)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        [bar, labels, cancelButton].forEach(row.addArrangedSubview)
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: ChatMetrics.composerVertical, leading: ChatMetrics.edge, bottom: 0, trailing: ChatMetrics.edge - (ChatMetrics.field - ChatMetrics.sendDiameter) / 2)
        addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.widthAnchor.constraint(equalToConstant: 3),
            bar.heightAnchor.constraint(equalTo: labels.heightAnchor),
            cancelButton.widthAnchor.constraint(equalToConstant: ChatMetrics.field),
            cancelButton.heightAnchor.constraint(equalToConstant: ChatMetrics.field)
        ])
    }
}

extension UIFont {
    /// The same font at another weight, keeping its Dynamic Type scaling.
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: 0)
    }
}
