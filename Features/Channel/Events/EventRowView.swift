import UIKit
import EmbrCore
import MidgarCore

/// One choice of a poll or outcome of a prediction: a bar filled to its share in the choice's colour, its title with a
/// crown while it leads and a trophy once it has won, its share, and a smaller line of votes or points under the title.
/// A choice that just gained shows the gain for a moment; once there is a result, the choices that lost fade back.
@MainActor
final class EventRowView: UIView {
    enum Size {
        /// One line, for a card with many choices.
        case slim
        /// Title over its votes or points, for a card with a few.
        case regular
        /// The details page: taller, with the votes or points always shown.
        case large

        var height: CGFloat {
            switch self {
            case .slim: 30
            case .regular: 42
            case .large: 54
            }
        }

        var titleSize: CGFloat {
            switch self {
            case .slim, .regular: 14
            case .large: 16
            }
        }
    }

    private let fill = CALayer()
    private let badge = UIImageView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let valueLabel = UILabel()
    private let gainLabel = PaddedLabel()
    private var heightConstraint: NSLayoutConstraint!
    private var share: CGFloat = 0
    private var hasShown = false
    private var size: Size = .regular
    private var wasWinner = false
    private let sheen = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.surfaceElevated.withAlphaComponent(0.7)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        clipsToBounds = true
        fill.cornerRadius = 10
        fill.cornerCurve = .continuous
        layer.addSublayer(fill)

        badge.contentMode = .scaleAspectFit
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.textColor = Theme.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        detailLabel.textColor = Theme.secondaryText
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .bold)
        valueLabel.textColor = Theme.primaryText
        valueLabel.textAlignment = .right
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        gainLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .heavy)
        gainLabel.textColor = .white
        gainLabel.layer.cornerRadius = 7
        gainLabel.layer.cornerCurve = .continuous
        gainLabel.clipsToBounds = true
        gainLabel.alpha = 0
        gainLabel.setContentHuggingPriority(.required, for: .horizontal)
        gainLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleRow = UIStackView(arrangedSubviews: [badge, titleLabel, gainLabel])
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 5
        let texts = UIStackView(arrangedSubviews: [titleRow, detailLabel])
        texts.axis = .vertical
        texts.spacing = 1
        let row = UIStackView(arrangedSubviews: [texts, valueLabel])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        heightConstraint = heightAnchor.constraint(equalToConstant: Size.regular.height)
        NSLayoutConstraint.activate([
            heightConstraint,
            badge.widthAnchor.constraint(equalToConstant: 13),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ row: EventTally.Row, kind: EventTally.Kind, phase: EventTally.Phase, color: UIColor, size: Size, gain: Int) {
        self.size = size
        heightConstraint.constant = size.height
        let finished = phase == .ended
        let lost = finished && !row.isWinner
        titleLabel.text = row.title
        titleLabel.font = .systemFont(ofSize: size.titleSize, weight: row.isLeader || row.isWinner ? .bold : .semibold)
        valueLabel.text = EventStyle.value(row)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: size == .large ? 18 : 15, weight: .bold)
        detailLabel.text = EventStyle.detail(row, kind: kind)
        detailLabel.isHidden = size == .slim
        let symbol = row.isWinner ? "trophy.fill" : (row.isLeader && !finished ? "crown.fill" : nil)
        badge.image = symbol.map { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)) } ?? nil
        badge.tintColor = row.isWinner ? NoticePalette.prize.color : color
        badge.isHidden = symbol == nil
        fill.backgroundColor = color.withAlphaComponent(row.isWinner ? 0.62 : (row.isLeader ? 0.48 : 0.3)).cgColor
        alpha = lost ? 0.55 : 1
        gainLabel.backgroundColor = color
        accessibilityLabel = row.title
        accessibilityValue = [String(localized: "\(row.percent) percent"), EventStyle.detail(row, kind: kind)]
            .joined(separator: ", ") + (row.isWinner ? ", " + String(localized: "Winner") : (row.isLeader && !finished ? ", " + String(localized: "Leading") : ""))
        setShare(CGFloat(row.share))
        if gain > 0, hasShown { flashGain(gain) }
        if row.isWinner, !wasWinner, hasShown || phase == .ended { celebrate() }
        wasWinner = row.isWinner
        hasShown = true
    }

    private func setShare(_ value: CGFloat) {
        let target = max(0, min(1, value))
        guard target != share || fill.frame.height != bounds.height else { return }
        share = target
        let frame = CGRect(x: 0, y: 0, width: bounds.width * share, height: bounds.height)
        guard hasShown, !Motion.reduced, window != nil else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.frame = frame
            CATransaction.commit()
            return
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.55)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1))
        fill.frame = frame
        CATransaction.commit()
    }

    /// A band of light sweeps across the winning bar once, and the trophy pops.
    private func celebrate() {
        guard !Motion.reduced else { return }
        sheen.colors = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.withAlphaComponent(0.55).cgColor, UIColor.white.withAlphaComponent(0).cgColor]
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        sheen.frame = CGRect(x: -bounds.width * 0.4, y: 0, width: bounds.width * 0.4, height: bounds.height)
        if sheen.superlayer == nil { layer.insertSublayer(sheen, above: fill) }
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.preferredFrameRateRange = MidgarFrameRate.motion.range()
        sweep.fromValue = -bounds.width * 0.2
        sweep.toValue = bounds.width * 1.2
        sweep.duration = 0.9
        sweep.beginTime = CACurrentMediaTime() + 0.25
        sweep.fillMode = .backwards
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sheen.add(sweep, forKey: "sweep")
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.preferredFrameRateRange = MidgarFrameRate.motion.range()
        pop.values = [1, 1.6, 0.9, 1]
        pop.keyTimes = [0, 0.35, 0.7, 1]
        pop.duration = 0.6
        badge.layer.add(pop, forKey: "pop")
    }

    private func flashGain(_ gain: Int) {
        gainLabel.text = "+" + ShortNumber.text(gain)
        gainLabel.layer.removeAllAnimations()
        guard !Motion.reduced else { return }
        gainLabel.alpha = 1
        gainLabel.transform = CGAffineTransform(translationX: 0, y: 4).scaledBy(x: 0.8, y: 0.8)
        UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.gainLabel.transform = .identity
        }
        UIView.animate(withDuration: 0.5, delay: 1.6, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.gainLabel.alpha = 0
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * share, height: bounds.height)
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        backgroundColor = Theme.surfaceElevated.withAlphaComponent(0.7)
    }
}

/// A label with room around its text, for the small gain chips.
@MainActor
final class PaddedLabel: UILabel {
    var insets = UIEdgeInsets(top: 1, left: 5, bottom: 1, right: 5)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
}
