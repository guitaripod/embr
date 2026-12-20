import UIKit
import EmbrCore

/// The channel page's poll or prediction over the top of chat. Open, it shows every choice as a bar with its share,
/// votes or points, the leader's crown, the result's trophy and the facts under them; folded, it is one line with the
/// standing, the clock and a thin bar of every share, so the race stays in sight without covering the chat. A tap
/// opens or folds it, a swipe up or sideways throws it away, a swipe down opens the pill, the close button is a full
/// finger wide, and a long press offers the details, hiding it and how polls should arrive.
@MainActor
final class ChannelEventCardView: UIView {
    var onOpen: (() -> Void)?
    var onFold: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onDetails: (() -> Void)?
    var menuProvider: (() -> UIMenu?)?

    private(set) var presentation: EventCardPolicy.Presentation = .hidden
    private let glass = Glass.view(cornerRadius: 18)
    private let iconBadge = UIView()
    private let iconView = UIImageView()
    private let overlineLabel = UILabel()
    private let titleLabel = UILabel()
    private let clock = EventClockView()
    private let closeButton = EventCloseButton(type: .system)
    private let header = UIStackView()
    private let rowsStack = UIStackView()
    private let footerLabel = UILabel()
    private let detailsButton = UIButton(type: .system)
    private let footer = UIStackView()
    private let body = UIStackView()
    private let shareBar = EventShareBar()
    private var rows: [EventRowView] = []
    private var tally: EventTally?
    private var panStart: CGPoint = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Draws the tally; `gains` are each row's gain since the last look.
    func show(_ tally: EventTally, gains: [Int], now: Double) {
        self.tally = tally
        let tint = tally.kind == .prediction && tally.rows.count == 2 ? EventStyle.predictionBlue : Theme.accent
        iconView.image = UIImage(systemName: EventStyle.symbol(for: tally))
        iconBadge.backgroundColor = tint.withAlphaComponent(0.2)
        iconView.tintColor = tint
        titleLabel.text = tally.title
        clock.show(tally, now: now)
        let size: EventRowView.Size = tally.rows.count > 4 ? .slim : .regular
        setRowCount(tally.rows.count)
        for (index, row) in tally.rows.enumerated() {
            rows[index].show(row, kind: tally.kind, phase: tally.phase, color: EventStyle.color(for: tally, row: index), size: size, gain: index < gains.count ? gains[index] : 0)
        }
        footerLabel.text = EventStyle.footer(tally)
        shareBar.show(tally.rows.map { CGFloat($0.share) }, colors: tally.rows.indices.map { EventStyle.color(for: tally, row: $0) })
        applyText()
        accessibilityLabel = EventStyle.accessibilityLabel(tally, now: now)
    }

    /// Moves the clock on; called once a second.
    func tick(now: Double) {
        guard let tally else { return }
        clock.show(tally, now: now)
        header.accessibilityLabel = EventStyle.accessibilityLabel(tally, now: now)
    }

    /// Opens or folds the card. The caller animates the layout around it.
    func setPresentation(_ presentation: EventCardPolicy.Presentation) {
        guard presentation != self.presentation else { return }
        self.presentation = presentation
        let open = presentation == .open
        body.isHidden = !open
        body.alpha = open ? 1 : 0
        shareBar.isHidden = open
        shareBar.alpha = open ? 0 : 1
        applyText()
    }

    func pause() { clock.pause() }

    private func applyText() {
        guard let tally else { return }
        let open = presentation == .open
        titleLabel.numberOfLines = open ? 3 : 1
        titleLabel.font = .systemFont(ofSize: open ? 16 : 15, weight: .bold)
        if open, tally.phase.isFinal {
            overlineLabel.text = EventStyle.standing(tally)
            overlineLabel.textColor = tally.phase == .ended ? UIColor.resultGold : Theme.secondaryText
        } else if open {
            var overline = EventStyle.kindName(tally).uppercased()
            if let creator = tally.createdBy, !creator.isEmpty { overline += " · " + String(localized: "by \(creator)") }
            overlineLabel.text = overline
            overlineLabel.textColor = Theme.secondaryText
        } else {
            overlineLabel.text = EventStyle.standing(tally)
            overlineLabel.textColor = tally.phase == .ended ? UIColor.resultGold : Theme.secondaryText
        }
        header.accessibilityLabel = EventStyle.accessibilityLabel(tally, now: Date().timeIntervalSince1970)
        header.accessibilityHint = open ? String(localized: "Folds the card") : String(localized: "Opens the card")
    }

    private func setRowCount(_ count: Int) {
        while rows.count < count {
            let row = EventRowView()
            rows.append(row)
            rowsStack.addArrangedSubview(row)
        }
        for (index, row) in rows.enumerated() { row.isHidden = index >= count }
    }

    private func build() {
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)
        addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        if !Glass.isAvailable {
            glass.contentView.backgroundColor = Theme.surface.withAlphaComponent(0.9)
        }
        buildHeader()
        buildBody()
        let content = UIStackView(arrangedSubviews: [header, body])
        content.axis = .vertical
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        shareBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(shareBar)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            shareBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            shareBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            shareBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            shareBar.heightAnchor.constraint(equalToConstant: 4),
        ])
        body.isHidden = true
        body.alpha = 0
        addGestures()
        accessibilityElements = [header, rowsStack, footer, closeButton]
    }

    private func buildHeader() {
        iconBadge.layer.cornerRadius = 15
        iconBadge.layer.cornerCurve = .continuous
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconBadge.widthAnchor.constraint(equalToConstant: 30),
            iconBadge.heightAnchor.constraint(equalToConstant: 30),
            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),
        ])
        overlineLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        overlineLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = Theme.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        overlineLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let texts = UIStackView(arrangedSubviews: [overlineLabel, titleLabel])
        texts.axis = .vertical
        texts.spacing = 1

        var close = UIButton.Configuration.plain()
        close.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        close.baseForegroundColor = Theme.secondaryText
        close.background.backgroundColor = Theme.secondaryText.withAlphaComponent(0.14)
        close.background.cornerRadius = 14
        close.cornerStyle = .capsule
        close.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        closeButton.configuration = close
        closeButton.accessibilityLabel = String(localized: "Hide")
        closeButton.accessibilityHint = String(localized: "Hides this poll or prediction")
        closeButton.addAction(UIAction { [weak self] _ in self?.throwAway(direction: CGPoint(x: 0, y: -1)) }, for: .touchUpInside)
        let closeHost = UIView()
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeHost.addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeHost.widthAnchor.constraint(equalToConstant: 44),
            closeHost.heightAnchor.constraint(equalToConstant: 44),
            closeButton.centerXAnchor.constraint(equalTo: closeHost.centerXAnchor),
            closeButton.centerYAnchor.constraint(equalTo: closeHost.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeButton.heightAnchor.constraint(equalToConstant: 28),
        ])

        [iconBadge, texts, clock, closeHost].forEach(header.addArrangedSubview)
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 9
        header.setCustomSpacing(4, after: clock)
        header.isAccessibilityElement = true
        header.accessibilityTraits = .button
    }

    private func buildBody() {
        rowsStack.axis = .vertical
        rowsStack.spacing = 5
        footerLabel.font = .systemFont(ofSize: 12, weight: .medium)
        footerLabel.textColor = Theme.secondaryText
        footerLabel.numberOfLines = 2
        footerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var details = UIButton.Configuration.plain()
        details.title = String(localized: "Details")
        details.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold))
        details.imagePlacement = .trailing
        details.imagePadding = 3
        details.baseForegroundColor = Theme.accent
        details.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        details.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 13, weight: .semibold)
            return attributes
        }
        detailsButton.configuration = details
        detailsButton.setContentHuggingPriority(.required, for: .horizontal)
        detailsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        detailsButton.addAction(UIAction { [weak self] _ in self?.onDetails?() }, for: .touchUpInside)
        [footerLabel, detailsButton].forEach(footer.addArrangedSubview)
        footer.axis = .horizontal
        footer.alignment = .center
        footer.spacing = 6
        [rowsStack, footer].forEach(body.addArrangedSubview)
        body.axis = .vertical
        body.spacing = 6
        body.isLayoutMarginsRelativeArrangement = true
        body.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 8)
    }

    private func addGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        addGestureRecognizer(pan)
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        guard !closeButton.point(inside: gesture.location(in: closeButton), with: nil),
              !(presentation == .open && detailsButton.bounds.contains(gesture.location(in: detailsButton))),
              bounds.contains(point) else { return }
        Haptics.selection()
        presentation == .open ? onFold?() : onOpen?()
    }

    /// Follows the finger: up or sideways the card goes with it and, past a third of its height or flicked, is thrown
    /// away; down it stretches a little and, from the pill, opens.
    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: superview)
        let velocity = gesture.velocity(in: superview)
        switch gesture.state {
        case .began:
            Haptics.prepareImpact(.light)
        case .changed:
            let sideways = abs(translation.x) > abs(translation.y)
            let x = sideways ? translation.x : 0
            let y = sideways ? 0 : (translation.y < 0 ? translation.y : rubberBand(translation.y))
            transform = CGAffineTransform(translationX: x, y: y)
            let travel = sideways ? abs(x) / max(1, bounds.width) : max(0, -y) / max(1, bounds.height)
            alpha = 1 - min(0.6, travel)
        case .ended, .cancelled, .failed:
            let sideways = abs(translation.x) > abs(translation.y)
            let throwsUp = !sideways && (translation.y < -bounds.height / 3 || velocity.y < -700)
            let throwsSide = sideways && (abs(translation.x) > bounds.width / 3 || abs(velocity.x) > 800)
            if gesture.state == .ended, throwsUp || throwsSide {
                let direction = throwsSide ? CGPoint(x: translation.x > 0 ? 1 : -1, y: 0) : CGPoint(x: 0, y: -1)
                throwAway(direction: direction, velocity: throwsSide ? abs(velocity.x) : abs(velocity.y))
                return
            }
            let opens = gesture.state == .ended && !sideways && presentation == .pill && (translation.y > 24 || velocity.y > 500)
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = .identity
                self.alpha = 1
            }
            if opens {
                Haptics.selection()
                onOpen?()
            }
        default:
            break
        }
    }

    private func rubberBand(_ offset: CGFloat) -> CGFloat {
        let limit: CGFloat = 40
        return limit * (1 - 1 / (offset / limit + 1))
    }

    /// Throws the card off in a direction, then tells the page it is gone.
    private func throwAway(direction: CGPoint, velocity: CGFloat = 0) {
        Haptics.impact(.light)
        guard !Motion.reduced else {
            onDismiss?()
            return
        }
        let distance = max(bounds.width, bounds.height) + 60
        let duration = min(0.32, max(0.16, Double(distance / max(velocity, 900))))
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
            self.transform = CGAffineTransform(translationX: direction.x * distance, y: direction.y * distance)
            self.alpha = 0
        } completion: { _ in
            self.onDismiss?()
        }
    }

    /// Puts the card back where it belongs after it was thrown away, so it can show the next event.
    func resetPosition() {
        transform = .identity
        alpha = 1
    }
}

extension ChannelEventCardView: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let menu = menuProvider?() else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }
}

extension UIColor {
    /// A yellow that stays readable on a light card: deeper in light mode, as bright as the system's in dark mode.
    static var resultGold: UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? .systemYellow : UIColor(red: 0.78, green: 0.55, blue: 0.0, alpha: 1) }
    }
}

/// The card's close button: a small circle that answers a full finger's width around it.
@MainActor
final class EventCloseButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -10, dy: -10).contains(point)
    }
}

/// Every choice's share side by side in one thin bar, for the folded card.
@MainActor
final class EventShareBar: UIView {
    private var segments: [CALayer] = []
    private var shares: [CGFloat] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.secondaryText.withAlphaComponent(0.16)
        layer.cornerRadius = 2
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ shares: [CGFloat], colors: [UIColor]) {
        while segments.count < shares.count {
            let segment = CALayer()
            layer.addSublayer(segment)
            segments.append(segment)
        }
        for (index, segment) in segments.enumerated() {
            segment.isHidden = index >= shares.count
            if index < colors.count { segment.backgroundColor = colors[index].cgColor }
        }
        let animated = !self.shares.isEmpty && self.shares.count == shares.count && window != nil && !Motion.reduced
        self.shares = shares
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.55)
        } else {
            CATransaction.setDisableActions(true)
        }
        place()
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        CATransaction.commit()
    }

    private func place() {
        var x: CGFloat = 0
        let gap: CGFloat = shares.filter { $0 > 0 }.count > 1 ? 1.5 : 0
        for (index, share) in shares.enumerated() where index < segments.count {
            let width = max(0, bounds.width * share - (share > 0 ? gap : 0))
            segments[index].frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            x += width + (share > 0 ? gap : 0)
        }
    }
}
