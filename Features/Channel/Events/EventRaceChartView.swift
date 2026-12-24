import UIKit
import EmbrCore

/// How each choice's share moved while the page watched: one line per choice in its colour over a 0 to 100% grid, the
/// leader's line drawn thicker with a dot at its newest point.
@MainActor
final class EventRaceChartView: UIView {
    private var lines: [CAShapeLayer] = []
    private var dots: [CALayer] = []
    private let grid = CAShapeLayer()
    private let labels = (0..<3).map { _ in UILabel() }
    private var history = EventHistory()
    private var colors: [UIColor] = []
    private var leaders: Set<Int> = []
    private let inset = UIEdgeInsets(top: 8, left: 42, bottom: 8, right: 10)

    override init(frame: CGRect) {
        super.init(frame: frame)
        grid.fillColor = UIColor.clear.cgColor
        grid.lineWidth = 1
        grid.lineDashPattern = [2, 4]
        layer.addSublayer(grid)
        for (index, label) in labels.enumerated() {
            label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            label.textColor = Theme.secondaryText
            label.text = ShortNumber.percent([100, 50, 0][index])
            label.textAlignment = .right
            addSubview(label)
        }
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "How the shares moved")
        applyGridColor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var hasLine: Bool { history.samples.count >= 2 }

    func show(_ history: EventHistory, tally: EventTally) {
        self.history = history
        colors = tally.rows.indices.map { EventStyle.color(for: tally, row: $0) }
        leaders = Set(tally.rows.indices.filter { tally.rows[$0].isLeader || tally.rows[$0].isWinner })
        while lines.count < colors.count {
            let line = CAShapeLayer()
            line.fillColor = UIColor.clear.cgColor
            line.lineJoin = .round
            line.lineCap = .round
            layer.addSublayer(line)
            lines.append(line)
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
            dot.cornerRadius = 3.5
            layer.addSublayer(dot)
            dots.append(dot)
        }
        accessibilityValue = tally.rows.map { "\($0.title) \(ShortNumber.percent($0.percent))" }.joined(separator: ", ")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let plot = bounds.inset(by: inset)
        guard plot.width > 0, plot.height > 0 else { return }
        for (index, label) in labels.enumerated() {
            let y = plot.minY + plot.height * CGFloat(index) / 2
            label.frame = CGRect(x: 0, y: y - 7, width: inset.left - 6, height: 14)
        }
        let gridPath = UIBezierPath()
        for step in 0...2 {
            let y = plot.minY + plot.height * CGFloat(step) / 2
            gridPath.move(to: CGPoint(x: plot.minX, y: y))
            gridPath.addLine(to: CGPoint(x: plot.maxX, y: y))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        grid.path = gridPath.cgPath
        drawLines(in: plot)
        CATransaction.commit()
    }

    private func drawLines(in plot: CGRect) {
        let samples = history.samples
        let start = samples.first?.time ?? 0
        let span = max(1, (samples.last?.time ?? 0) - start)
        for (index, line) in lines.enumerated() {
            let visible = index < colors.count && samples.count >= 2
            line.isHidden = !visible
            dots[index].isHidden = !visible
            guard visible else { continue }
            let path = UIBezierPath()
            var last = CGPoint.zero
            for (step, sample) in samples.enumerated() {
                let share = index < sample.shares.count ? sample.shares[index] : 0
                let point = CGPoint(
                    x: plot.minX + plot.width * CGFloat((sample.time - start) / span),
                    y: plot.maxY - plot.height * CGFloat(share)
                )
                step == 0 ? path.move(to: point) : path.addLine(to: point)
                last = point
            }
            let leads = leaders.contains(index)
            line.path = path.cgPath
            line.strokeColor = colors[index].withAlphaComponent(leads ? 1 : 0.7).cgColor
            line.lineWidth = leads ? 3 : 1.75
            line.zPosition = leads ? 2 : 1
            dots[index].backgroundColor = colors[index].cgColor
            dots[index].position = last
            dots[index].zPosition = 3
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyGridColor()
    }

    private func applyGridColor() {
        grid.strokeColor = Theme.secondaryText.resolvedColor(with: traitCollection).withAlphaComponent(0.3).cgColor
    }
}
