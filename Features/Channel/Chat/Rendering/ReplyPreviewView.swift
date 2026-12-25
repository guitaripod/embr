import UIKit
import EmbrCore

/// The line above a reply naming the message it answers, joined to the reply below by a curved connector that starts
/// over the reply's first badge or name.
final class ReplyPreviewView: UIView {
    private let hookLayer = CAShapeLayer()
    private let label = UILabel()

    private static let hookX: CGFloat = 6
    private static let hookReach: CGFloat = 10
    private static let hookWidth: CGFloat = 1.5
    private static let textLeading = hookX + hookReach + 6

    #if os(tvOS)
    private static let fontSize: CGFloat = 11
    #else
    private static let fontSize: CGFloat = 12
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        hookLayer.fillColor = UIColor.clear.cgColor
        hookLayer.lineWidth = Self.hookWidth
        hookLayer.lineCap = .round
        hookLayer.lineJoin = .round
        layer.addSublayer(hookLayer)

        label.lineBreakMode = .byTruncatingTail
        label.numberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textLeading),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with reply: ReplyContext, marksName: Bool = true) {
        label.attributedText = Self.text(for: reply, marksName: marksName)
    }

    private static func text(for reply: ReplyContext, marksName: Bool) -> NSAttributedString {
        let text = NSMutableAttributedString(
            string: (marksName ? "@" : "") + reply.parentDisplayName + (marksName ? " " : "  "),
            attributes: [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: Theme.secondaryText,
            ]
        )
        text.append(NSAttributedString(
            string: reply.parentText,
            attributes: [
                .font: UIFont.systemFont(ofSize: fontSize),
                .foregroundColor: Theme.secondaryText,
            ]
        ))
        return text
    }

    private static func hook(in bounds: CGRect) -> UIBezierPath {
        let path = UIBezierPath()
        let x = bounds.minX + hookX, mid = bounds.midY
        let radius: CGFloat = 5
        path.move(to: CGPoint(x: x, y: bounds.maxY + 2))
        path.addLine(to: CGPoint(x: x, y: mid + radius))
        path.addQuadCurve(to: CGPoint(x: x + radius, y: mid), controlPoint: CGPoint(x: x, y: mid))
        path.addLine(to: CGPoint(x: x + hookReach, y: mid))
        return path
    }

    /// Draws the line into the current context, for a chat drawn outside of its list.
    static func draw(_ reply: ReplyContext, in bounds: CGRect) {
        let path = hook(in: bounds)
        path.lineWidth = hookWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        UIColor.tertiaryLabel.setStroke()
        path.stroke()
        let text = text(for: reply, marksName: true), height = text.size().height
        let frame = CGRect(x: bounds.minX + textLeading, y: bounds.midY - height / 2, width: bounds.width - textLeading, height: height)
        text.draw(with: frame, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hookLayer.path = Self.hook(in: bounds).cgPath
        hookLayer.strokeColor = UIColor.tertiaryLabel.resolvedColor(with: traitCollection).cgColor
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsLayout()
    }
}
