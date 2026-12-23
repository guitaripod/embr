import UIKit

/// Views in a row, each as wide as it wants to be, that goes on in the next line where a line is full. Every line stands in
/// the middle.
@MainActor
final class WrappingRow: UIView {
    private let views: [UIView]
    private let spacing: CGFloat
    private let lineSpacing: CGFloat
    private var measuredWidth: CGFloat = 0

    init(_ views: [UIView], spacing: CGFloat = 0, lineSpacing: CGFloat = 0) {
        self.views = views
        self.spacing = spacing
        self.lineSpacing = lineSpacing
        super.init(frame: .zero)
        views.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: height(of: lines(in: bounds.width > 0 ? bounds.width : .greatestFiniteMagnitude)))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let isMirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        var top: CGFloat = 0
        for line in lines(in: bounds.width) {
            let width = Self.width(of: line, spacing: spacing), height = Self.height(of: line)
            var start = ((bounds.width - width) / 2).rounded()
            for (view, size) in line {
                let x = isMirrored ? bounds.width - start - size.width : start
                view.frame = CGRect(x: x, y: top + ((height - size.height) / 2).rounded(), width: size.width, height: size.height)
                start += size.width + spacing
            }
            top += height + lineSpacing
        }
        guard bounds.width != measuredWidth else { return }
        measuredWidth = bounds.width
        invalidateIntrinsicContentSize()
    }

    private func lines(in width: CGFloat) -> [[(view: UIView, size: CGSize)]] {
        var lines: [[(view: UIView, size: CGSize)]] = []
        for view in views where !view.isHidden {
            let wanted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            let item = (view: view, size: CGSize(width: min(wanted.width.rounded(.up), width), height: wanted.height.rounded(.up)))
            if let last = lines.last, Self.width(of: last + [item], spacing: spacing) <= width {
                lines[lines.count - 1].append(item)
            } else {
                lines.append([item])
            }
        }
        return lines
    }

    private func height(of lines: [[(view: UIView, size: CGSize)]]) -> CGFloat {
        lines.map(Self.height(of:)).reduce(0, +) + lineSpacing * CGFloat(max(0, lines.count - 1))
    }

    private static func height(of line: [(view: UIView, size: CGSize)]) -> CGFloat {
        line.map(\.size.height).max() ?? 0
    }

    private static func width(of line: [(view: UIView, size: CGSize)], spacing: CGFloat) -> CGFloat {
        line.map(\.size.width).reduce(0, +) + spacing * CGFloat(max(0, line.count - 1))
    }
}
