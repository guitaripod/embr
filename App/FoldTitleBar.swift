import UIKit

/// A navigation title control that stays on the leading page while a vertical fold crosses the
/// window. The navigation bar centres a title view, and the centre is where the crease lands in
/// book pose, so the title view takes the width of the leading page and the control sits at its
/// start: the bar's own centring then lands it left of the fold.
@MainActor
final class FoldTitleBar: UIView {
    private let content: UIView
    private var width: NSLayoutConstraint!

    init(content: UIView) {
        self.content = content
        super.init(frame: .zero)
        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        width = widthAnchor.constraint(equalToConstant: content.intrinsicContentSize.width)
        NSLayoutConstraint.activate([
            width,
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Reads the window it is in on every layout pass: the fold arrives after the first one, and
    /// leaving it puts the control back in the middle.
    func update(in host: UIView) {
        let insets = host.safeAreaInsets
        let contentWidth = host.bounds.width - insets.left - insets.right
        var folded = false
        if case .vertical? = Fold.region(in: host) { folded = true }
        let natural = content.intrinsicContentSize.width
        let wanted = folded ? max(natural, contentWidth - 32) : natural
        guard abs(width.constant - wanted) > 0.5 else { return }
        width.constant = wanted
    }
}
