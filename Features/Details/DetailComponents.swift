import UIKit
import EmbrCore
import MidgarCore

@MainActor
enum DetailStyle {
    static let gutter: CGFloat = 16
    static let sectionSpacing: CGFloat = 28
    static let maxContentWidth: CGFloat = 880
    static let cornerRadius: CGFloat = 14

    static func font(_ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight, rounded: Bool = false) -> UIFont {
        var font = UIFont.systemFont(ofSize: size, weight: weight)
        if rounded, let descriptor = font.fontDescriptor.withDesign(.rounded) {
            font = UIFont(descriptor: descriptor, size: size)
        }
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }

    static func label(_ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight = .regular, color: UIColor = Theme.primaryText, lines: Int = 1) -> UILabel {
        let label = UILabel()
        label.font = font(style, size: size, weight: weight)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = lines
        return label
    }

    static func card() -> UIView {
        let view = UIView()
        view.backgroundColor = Theme.surface
        view.layer.cornerRadius = cornerRadius
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        return view
    }

    static func compactNumber(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    static func hours(_ seconds: TimeInterval) -> String {
        let hours = seconds / 3600
        if hours < 1 { return String(localized: "\(Int((seconds / 60).rounded())) min") }
        if hours < 10 { return String(localized: "\(hours.formatted(.number.precision(.fractionLength(0...1)))) h") }
        return String(localized: "\(Int(hours.rounded())) h")
    }
}

/// A titled block of a detail page, with an optional button at the end of its title line.
@MainActor
final class DetailSection: UIStackView {
    let titleLabel = DetailStyle.label(.title3, size: 20, weight: .bold)
    private let header = UIStackView()

    init(title: String, content: [UIView], action: (title: String, handler: () -> Void)? = nil) {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 12
        titleLabel.text = title
        titleLabel.accessibilityTraits = .header
        header.axis = .horizontal
        header.alignment = .firstBaseline
        header.addArrangedSubview(titleLabel)
        header.addArrangedSubview(UIView())
        if let action {
            var config = UIButton.Configuration.plain()
            config.title = action.title
            config.contentInsets = .zero
            config.baseForegroundColor = Theme.accent
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = DetailStyle.font(.subheadline, size: 15, weight: .semibold)
                return attributes
            }
            let button = UIButton(configuration: config)
            button.addAction(UIAction { _ in action.handler() }, for: .touchUpInside)
            header.addArrangedSubview(button)
        }
        addArrangedSubview(header)
        content.forEach(addArrangedSubview)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
}

/// Numbers in tiles, two to a row in a narrow window and four in a wide one.
@MainActor
enum StatGrid {
    struct Stat {
        let value: String
        let caption: String
        let symbol: String?
        let color: UIColor?

        init(value: String, caption: String, symbol: String? = nil, color: UIColor? = nil) {
            self.value = value
            self.caption = caption
            self.symbol = symbol
            self.color = color
        }
    }

    static func make(_ stats: [Stat]) -> UIView {
        AdaptiveGrid(stats.map(tile), compactColumns: 2, regularColumns: 4, spacing: 10)
    }

    private static func tile(_ stat: Stat) -> UIView {
        let card = DetailStyle.card()
        let value = DetailStyle.label(.title2, size: 22, weight: .bold, color: stat.color ?? Theme.primaryText)
        value.font = DetailStyle.font(.title2, size: 22, weight: .bold, rounded: true)
        value.text = stat.value
        value.adjustsFontSizeToFitWidth = true
        value.minimumScaleFactor = 0.6
        let caption = DetailStyle.label(.caption1, size: 12, weight: .medium, color: Theme.secondaryText, lines: 2)
        caption.text = stat.caption
        let top = UIStackView(arrangedSubviews: [value])
        top.spacing = 6
        top.alignment = .center
        if let symbol = stat.symbol {
            let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))
            icon.tintColor = stat.color ?? Theme.accent
            icon.setContentHuggingPriority(.required, for: .horizontal)
            top.insertArrangedSubview(icon, at: 0)
        }
        let stack = UIStackView(arrangedSubviews: [top, caption])
        stack.axis = .vertical
        stack.spacing = 2
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
        ])
        card.isAccessibilityElement = true
        card.accessibilityLabel = "\(stat.caption): \(stat.value)"
        return card
    }
}

/// Views in rows, fewer to a row in a narrow window than in a wide one, rebuilt when the window's width class changes.
/// The last row's views share its whole width, so none stands beside a hole.
@MainActor
final class AdaptiveGrid: UIStackView {
    private let items: [UIView]
    private let compactColumns: Int
    private let regularColumns: Int
    private var columns = 0

    init(_ items: [UIView], compactColumns: Int, regularColumns: Int, spacing: CGFloat) {
        self.items = items
        self.compactColumns = compactColumns
        self.regularColumns = regularColumns
        super.init(frame: .zero)
        axis = .vertical
        self.spacing = spacing
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (grid: AdaptiveGrid, _) in grid.rebuild() }
        rebuild()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func rebuild() {
        let wanted = Self.columns(for: items.count, atMost: traitCollection.horizontalSizeClass == .regular ? regularColumns : compactColumns)
        guard wanted != columns else { return }
        columns = wanted
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for start in stride(from: 0, to: items.count, by: columns) {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = spacing
            row.distribution = .fillEqually
            items[start..<min(start + columns, items.count)].forEach(row.addArrangedSubview)
            addArrangedSubview(row)
        }
    }

    /// One column fewer when a wide window would leave a single view on the last row.
    private static func columns(for count: Int, atMost most: Int) -> Int {
        most > 2 && count > most && count % most == 1 ? most - 1 : most
    }
}

/// Facts as label and value rows on one card.
@MainActor
final class FactList: UIView {
    init(_ facts: [(String, String)]) {
        super.init(frame: .zero)
        let card = DetailStyle.card()
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        for (index, fact) in facts.enumerated() {
            let key = DetailStyle.label(.subheadline, size: 15, weight: .regular, color: Theme.secondaryText, lines: 2)
            key.text = fact.0
            key.setContentHuggingPriority(.required, for: .horizontal)
            key.setContentCompressionResistancePriority(.required, for: .horizontal)
            let value = DetailStyle.label(.subheadline, size: 15, weight: .medium, lines: 0)
            value.text = fact.1
            value.textAlignment = .right
            let row = UIStackView(arrangedSubviews: [key, value])
            row.spacing = 16
            row.alignment = .firstBaseline
            row.isLayoutMarginsRelativeArrangement = true
            row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 14)
            row.isAccessibilityElement = true
            row.accessibilityLabel = "\(fact.0): \(fact.1)"
            stack.addArrangedSubview(row)
            if index < facts.count - 1 {
                let line = UIView()
                line.backgroundColor = .separator
                line.translatesAutoresizingMaskIntoConstraints = false
                let holder = UIView()
                holder.addSubview(line)
                NSLayoutConstraint.activate([
                    line.heightAnchor.constraint(equalToConstant: 1 / max(UITraitCollection.current.displayScale, 1)),
                    line.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 14),
                    line.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
                    line.topAnchor.constraint(equalTo: holder.topAnchor),
                    line.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
                ])
                stack.addArrangedSubview(holder)
            }
        }
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// Text cut to a few lines with a button that shows the rest.
@MainActor
final class ExpandableText: UIStackView {
    private let label = DetailStyle.label(.body, size: 16, weight: .regular, lines: 5)
    private let more = UIButton(configuration: .plain())
    private let collapsedLines: Int

    init(_ text: String, lines: Int = 5) {
        collapsedLines = lines
        super.init(frame: .zero)
        axis = .vertical
        alignment = .leading
        spacing = 4
        label.text = text
        label.numberOfLines = lines
        var config = UIButton.Configuration.plain()
        config.title = String(localized: "More")
        config.contentInsets = .zero
        config.baseForegroundColor = Theme.accent
        more.configuration = config
        more.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .touchUpInside)
        addArrangedSubview(label)
        addArrangedSubview(more)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard label.numberOfLines != 0, label.bounds.width > 0 else { return }
        let full = (label.text ?? "").boundingRect(
            with: CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude),
            options: .usesLineFragmentOrigin, attributes: [.font: label.font as Any], context: nil
        ).height
        let hidden = full <= label.font.lineHeight * CGFloat(collapsedLines) + 1
        if more.isHidden != hidden { more.isHidden = hidden }
    }

    private func toggle() {
        let expanding = label.numberOfLines != 0
        label.numberOfLines = expanding ? 0 : collapsedLines
        more.configuration?.title = expanding ? String(localized: "Less") : String(localized: "More")
        UIView.animate(withDuration: 0.25) { self.superview?.layoutIfNeeded() }
    }
}

/// A labelled bar for a share of something: a name, a bar filled to `fraction`, and a value.
@MainActor
final class BarRow: UIStackView {
    init(title: String, value: String, fraction: CGFloat, color: UIColor = Theme.accent, onTap: (() -> Void)? = nil) {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 6
        let name = DetailStyle.label(.subheadline, size: 15, weight: .semibold)
        name.text = title
        let number = DetailStyle.label(.subheadline, size: 15, weight: .medium, color: Theme.secondaryText)
        number.text = value
        number.setContentHuggingPriority(.required, for: .horizontal)
        number.setContentCompressionResistancePriority(.required, for: .horizontal)
        let top = UIStackView(arrangedSubviews: [name, number])
        top.spacing = 8
        if onTap != nil {
            let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))
            chevron.tintColor = Theme.secondaryText
            chevron.setContentHuggingPriority(.required, for: .horizontal)
            top.addArrangedSubview(chevron)
        }
        let track = UIView()
        track.backgroundColor = .tertiarySystemFill
        track.layer.cornerRadius = 4
        let fill = UIView()
        fill.backgroundColor = color
        fill.layer.cornerRadius = 4
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)
        NSLayoutConstraint.activate([
            track.heightAnchor.constraint(equalToConstant: 8),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(0.02, min(fraction, 1))),
        ])
        addArrangedSubview(top)
        addArrangedSubview(track)
        isAccessibilityElement = true
        accessibilityLabel = "\(title), \(value)"
        if let onTap {
            accessibilityTraits = .button
            addGestureRecognizer(TapRecognizer(onTap))
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
}

/// A tap recognizer that calls a closure.
final class TapRecognizer: UITapGestureRecognizer {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(fire))
    }

    @objc private func fire() {
        Haptics.selection()
        handler()
    }
}

/// A score out of a hundred as a ring, coloured from red through amber to green, with a caption under it.
@MainActor
final class ScoreRing: UIStackView {
    private let ring = CAShapeLayer()
    private let track = CAShapeLayer()
    private let holder = UIView()
    private let fraction: CGFloat

    init(score: Int, caption: String, detail: String?) {
        fraction = CGFloat(max(0, min(score, 100))) / 100
        super.init(frame: .zero)
        axis = .vertical
        alignment = .center
        spacing = 6
        let color: UIColor = score >= 75 ? .systemGreen : (score >= 50 ? .systemYellow : .systemRed)
        track.strokeColor = color.withAlphaComponent(0.18).cgColor
        ring.strokeColor = color.cgColor
        for layer in [track, ring] {
            layer.fillColor = UIColor.clear.cgColor
            layer.lineWidth = 7
            layer.lineCap = .round
            holder.layer.addSublayer(layer)
        }
        ring.strokeEnd = fraction
        let number = DetailStyle.label(.title2, size: 22, weight: .heavy, color: Theme.primaryText)
        number.font = DetailStyle.font(.title2, size: 22, weight: .heavy, rounded: true)
        number.text = "\(score)"
        number.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(number)
        holder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            holder.widthAnchor.constraint(equalToConstant: 72),
            holder.heightAnchor.constraint(equalToConstant: 72),
            number.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            number.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
        ])
        let title = DetailStyle.label(.footnote, size: 13, weight: .semibold, lines: 2)
        title.text = caption
        title.textAlignment = .center
        addArrangedSubview(holder)
        addArrangedSubview(title)
        if let detail {
            let small = DetailStyle.label(.caption2, size: 11, weight: .regular, color: Theme.secondaryText, lines: 2)
            small.text = detail
            small.textAlignment = .center
            addArrangedSubview(small)
        }
        isAccessibilityElement = true
        accessibilityLabel = [caption, "\(score)", detail].compactMap { $0 }.joined(separator: ", ")
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = holder.bounds.insetBy(dx: 4, dy: 4)
        let path = UIBezierPath(arcCenter: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true)
        track.path = path.cgPath
        ring.path = path.cgPath
        track.frame = holder.bounds
        ring.frame = holder.bounds
    }
}

/// Seven bars for the days of the week, the busiest day full height, labelled with the day's initial.
@MainActor
final class WeekdayBars: UIStackView {
    init(counts: [Int], calendar: Calendar = .current) {
        super.init(frame: .zero)
        axis = .horizontal
        distribution = .fillEqually
        spacing = 8
        alignment = .bottom
        let top = max(counts.max() ?? 1, 1)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let names = calendar.standaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        for offset in 0..<7 {
            let day = (first + offset) % 7
            let count = counts.indices.contains(day) ? counts[day] : 0
            let bar = UIView()
            bar.backgroundColor = count == 0 ? .tertiarySystemFill : Theme.accent.withAlphaComponent(0.35 + 0.65 * CGFloat(count) / CGFloat(top))
            bar.layer.cornerRadius = 5
            bar.layer.cornerCurve = .continuous
            let holder = UIView()
            bar.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(bar)
            NSLayoutConstraint.activate([
                holder.heightAnchor.constraint(equalToConstant: 64),
                bar.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
                bar.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
                bar.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
                bar.heightAnchor.constraint(equalTo: holder.heightAnchor, multiplier: max(0.08, CGFloat(count) / CGFloat(top))),
            ])
            let letter = DetailStyle.label(.caption1, size: 12, weight: .semibold, color: Theme.secondaryText)
            letter.text = symbols[day]
            letter.textAlignment = .center
            let column = UIStackView(arrangedSubviews: [holder, letter])
            column.axis = .vertical
            column.spacing = 6
            column.isAccessibilityElement = true
            column.accessibilityLabel = String(localized: "\(names[day]): \(count) streams")
            addArrangedSubview(column)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
}
