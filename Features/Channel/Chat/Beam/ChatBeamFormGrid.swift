import UIKit

/// The beam's forms in equal columns: four to a line, and fewer where four would make their names much smaller.
@MainActor
final class ChatBeamFormGrid: UIView {
    private let chips: [WholeWordsButton]
    private var measuredWidth: CGFloat = 0

    private static let spacing: CGFloat = 8
    static let chipInset: CGFloat = 4
    /// How much smaller a name may get before a line holds fewer.
    private static let acceptable: CGFloat = 0.85

    init(_ chips: [WholeWordsButton]) {
        self.chips = chips
        super.init(frame: .zero)
        chips.forEach(addSubview)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (grid: ChatBeamFormGrid, _) in
            grid.measuredWidth = 0
            grid.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// How many stand in a line of `width`, whose longest name is `word` wide.
    static func columns(in width: CGFloat, word: CGFloat) -> Int {
        [4, 3].first { chipWidth(in: width, columns: $0) - 2 * chipInset >= word * acceptable } ?? 2
    }

    private static func chipWidth(in width: CGFloat, columns: Int) -> CGFloat {
        ((width - spacing * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down)
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: bounds.width > 0 ? frames(in: bounds.width).map(\.maxY).max() ?? 0 : 0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for (chip, frame) in zip(chips, frames(in: bounds.width)) { chip.frame = frame }
        guard bounds.width != measuredWidth else { return }
        measuredWidth = bounds.width
        invalidateIntrinsicContentSize()
    }

    private func frames(in width: CGFloat) -> [CGRect] {
        guard width > 0 else { return chips.map { _ in .zero } }
        let columns = Self.columns(in: width, word: chips.map(\.longestWord).max() ?? 0)
        let side = Self.chipWidth(in: width, columns: columns)
        chips.forEach { $0.room = side - 2 * Self.chipInset }
        let isMirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        var frames: [CGRect] = [], top: CGFloat = 0
        for start in stride(from: 0, to: chips.count, by: columns) {
            let line = chips[start..<min(start + columns, chips.count)]
            let height = line.map { $0.sizeThatFits(CGSize(width: side, height: .greatestFiniteMagnitude)).height.rounded(.up) }.max() ?? 0
            for place in 0..<line.count {
                let x = CGFloat(place) * (side + Self.spacing)
                frames.append(CGRect(x: isMirrored ? width - x - side : x, y: top, width: side, height: height))
            }
            top += height + Self.spacing
        }
        return frames
    }
}
