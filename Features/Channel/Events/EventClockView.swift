import UIKit
import EmbrCore

/// The time left on a poll or prediction: the minutes and seconds beside a ring that drains with the voting window. The
/// ring runs as one Core Animation from where it stands to empty at the deadline, so it moves smoothly without the page
/// redrawing it; the last ten seconds turn red and beat once a second. Out of time it shows a symbol for closing,
/// locked, the result or cancelled.
@MainActor
final class EventClockView: UIView {
    private let ring = CAShapeLayer()
    private let track = CAShapeLayer()
    private let symbolView = UIImageView()
    private let label = UILabel()
    private var ringTarget: (deadline: Double, fraction: Double)?
    private var lastSecond = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        track.fillColor = UIColor.clear.cgColor
        track.lineWidth = 2.5
        ring.fillColor = UIColor.clear.cgColor
        ring.lineWidth = 2.5
        ring.lineCap = .round
        let ringHost = UIView()
        ringHost.isUserInteractionEnabled = false
        ringHost.layer.addSublayer(track)
        ringHost.layer.addSublayer(ring)
        ringHost.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ringHost)
        symbolView.contentMode = .scaleAspectFit
        symbolView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 9, weight: .heavy)
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        ringHost.addSubview(symbolView)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        label.adjustsFontForContentSizeCategory = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [ringHost, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            ringHost.widthAnchor.constraint(equalToConstant: 18),
            ringHost.heightAnchor.constraint(equalToConstant: 18),
            symbolView.centerXAnchor.constraint(equalTo: ringHost.centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: ringHost.centerYAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let host = track.superlayer, host.bounds.width > 0 else { return }
        let rect = host.bounds.insetBy(dx: 1.5, dy: 1.5)
        let path = UIBezierPath(arcCenter: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        if track.path != path {
            track.frame = host.bounds
            ring.frame = host.bounds
            track.path = path
            ring.path = path
        }
    }

    /// Shows the clock for this moment; called once a second and whenever the tally changes.
    func show(_ tally: EventTally, now: Double) {
        let seconds = tally.secondsLeft(now: now)
        let urgent = tally.phase == .open && seconds <= 10
        let tint: UIColor = urgent ? NoticePalette.problem.color : (tally.phase.isFinal || tally.phase == .locked ? Theme.secondaryText : Theme.accent)
        label.textColor = tint
        ring.strokeColor = tint.cgColor
        track.strokeColor = tint.withAlphaComponent(0.22).cgColor
        symbolView.tintColor = tint
        switch tally.phase {
        case .open:
            label.text = EventStyle.clockText(seconds: seconds)
            symbolView.image = nil
            runRing(tally, now: now)
            if urgent, seconds != lastSecond, seconds > 0 { beat() }
        case .closing, .locked, .ended, .cancelled:
            label.text = EventStyle.clockCaption(tally)
            symbolView.image = UIImage(systemName: Self.symbol(tally.phase))
            stopRing(full: tally.phase != .closing)
        }
        lastSecond = seconds
    }

    private static func symbol(_ phase: EventTally.Phase) -> String {
        switch phase {
        case .open, .closing: "hourglass"
        case .locked: "lock.fill"
        case .ended: "checkmark"
        case .cancelled: "arrow.uturn.backward"
        }
    }

    /// Starts the ring's drain from where the window stands to empty at the deadline, unless it already runs to the
    /// same deadline from about the same place.
    private func runRing(_ tally: EventTally, now: Double) {
        guard let fraction = tally.remainingFraction(now: now) else {
            stopRing(full: true)
            return
        }
        if let target = ringTarget, target.deadline == tally.deadline, ring.animation(forKey: "drain") != nil { return }
        ringTarget = (tally.deadline, fraction)
        ring.removeAnimation(forKey: "drain")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = 0
        CATransaction.commit()
        guard !Motion.reduced else {
            ring.strokeEnd = fraction
            return
        }
        let drain = CABasicAnimation(keyPath: "strokeEnd")
        drain.fromValue = fraction
        drain.toValue = 0
        drain.duration = max(0.1, tally.deadline - now)
        drain.timingFunction = CAMediaTimingFunction(name: .linear)
        drain.isRemovedOnCompletion = false
        drain.fillMode = .forwards
        ring.add(drain, forKey: "drain")
    }

    private func stopRing(full: Bool) {
        ringTarget = nil
        ring.removeAnimation(forKey: "drain")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = full ? 1 : 0
        CATransaction.commit()
    }

    private func beat() {
        guard !Motion.reduced else { return }
        let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
        pulse.values = [1, 1.14, 1]
        pulse.keyTimes = [0, 0.35, 1]
        pulse.duration = 0.4
        label.layer.add(pulse, forKey: "beat")
    }

    /// The ring stops while the page is away; the next `show` starts it again from the right place.
    func pause() {
        stopRing(full: false)
    }
}
