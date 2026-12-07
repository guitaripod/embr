import UIKit

/// A live channel's viewer count at the trailing edge of its sidebar row: a red dot and the count.
final class LiveViewerCountView: UIStackView {
    init(count: Int) {
        super.init(frame: .zero)
        let dot = UIView()
        dot.backgroundColor = Theme.liveDot
        dot.layer.cornerRadius = 3.5
        dot.translatesAutoresizingMaskIntoConstraints = false
        let label = UILabel()
        label.text = ViewerFormat.string(count)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = Theme.secondaryText
        addArrangedSubview(dot)
        addArrangedSubview(label)
        axis = .horizontal
        alignment = .center
        spacing = 5
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "\(count) viewers")
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7)
        ])
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
}
