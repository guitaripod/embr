import UIKit

/// A navigation title control that stays on the leading page while a vertical fold crosses the
/// window. The navigation bar centres a title view, and the centre is where the crease lands in
/// book pose, so the title view takes the width of the leading page and the control sits at its
/// start: the bar's own centring then lands it left of the fold.
///
/// It also tells its owner how much width the bar really gave it. A crowded phone bar squeezes a
/// title view below the width it asks for and truncates whatever words are in it, so a control
/// can ask for the width of its widest look (`preferredWidth`) and draw a narrower one when the
/// bar gives it less (`widthChanged`), without the narrower look changing what it asks for.
@MainActor
final class FoldTitleBar: UIView {
    private let content: UIView
    private var width: NSLayoutConstraint!
    private var centred: NSLayoutConstraint!
    private var pinnedLeading: NSLayoutConstraint!
    private var lastReportedWidth: CGFloat = -1

    /// The width to ask the bar for in place of the control's own, such as its width with words
    /// while it shows symbols.
    var preferredWidth: CGFloat? {
        didSet { invalidateWanted() }
    }

    /// Called with the width the bar gave this view whenever it changes.
    var widthChanged: ((CGFloat) -> Void)?

    private var isFolded = false
    private weak var host: UIView?

    init(content: UIView) {
        self.content = content
        super.init(frame: .zero)
        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        width = widthAnchor.constraint(equalToConstant: content.intrinsicContentSize.width)
        centred = content.centerXAnchor.constraint(equalTo: centerXAnchor)
        pinnedLeading = content.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([
            width,
            centred,
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let given = bounds.width
        guard given > 0, abs(given - lastReportedWidth) > 0.5 else { return }
        lastReportedWidth = given
        widthChanged?(given)
    }

    /// Reads the window it is in on every layout pass: the fold arrives after the first one, and
    /// leaving it puts the control back in the middle.
    func update(in host: UIView) {
        self.host = host
        var folded = false
        if case .vertical? = Fold.region(in: host) { folded = true }
        if folded != isFolded {
            isFolded = folded
            centred.isActive = !folded
            pinnedLeading.isActive = folded
        }
        invalidateWanted()
    }

    private func invalidateWanted() {
        let natural = preferredWidth ?? content.intrinsicContentSize.width
        var wanted = natural
        if isFolded, let host {
            let insets = host.safeAreaInsets
            wanted = max(natural, host.bounds.width - insets.left - insets.right - 32)
        }
        guard abs(width.constant - wanted) > 0.5 else { return }
        width.constant = wanted
    }
}
