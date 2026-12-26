import UIKit

/// A page's title in the middle of its bar, drawn smaller where the buttons beside it leave too little room for the whole of
/// it, since the bar cuts a title of its own there. It is a stack around one label because the bar takes the shrinking from
/// a label it is handed itself.
@MainActor
final class FittingTitleView: UIStackView {
    private let label = UILabel()

    var text: String? {
        get { label.text }
        set { if label.text != newValue { label.text = newValue } }
    }

    init(_ text: String? = nil) {
        super.init(frame: .zero)
        label.text = text
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.maximumContentSizeCategory = .extraExtraExtraLarge
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.textAlignment = .center
        label.accessibilityTraits.insert(.header)
        addArrangedSubview(label)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// A title too long for its room even in its smallest letters is not drawn: one letter and three dots say nothing, and the
    /// room's tab has its name. VoiceOver reads it all the same.
    override func layoutSubviews() {
        super.layoutSubviews()
        let isCut = bounds.width > 0 && label.intrinsicContentSize.width * label.minimumScaleFactor > bounds.width
        label.textColor = isCut ? .clear : .label
    }
}

extension UIViewController {
    /// Keeps this page's title whole where its bar runs across a window as narrow as a phone's. A wider window has room for
    /// the bar's own title, and a bar down the side of an iPhone Duo knows its own place for it.
    func keepTitleWhole() {
        fitTitle()
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (page: UIViewController, _: UITraitCollection) in page.fitTitle() }
        VerticalBar.observe(self) { $0.fitTitle() }
    }

    /// Takes up a title that has changed on a page that keeps it whole. A page that has put something of its own in the
    /// title's place keeps it there, also as the window turns.
    func fitTitle() {
        guard navigationItem.titleView == nil || navigationItem.titleView is FittingTitleView else { return }
        guard traitCollection.horizontalSizeClass == .compact, !VerticalBar.isPresent(in: traitCollection) else {
            if navigationItem.titleView is FittingTitleView { navigationItem.titleView = nil }
            return
        }
        let fitting = navigationItem.titleView as? FittingTitleView ?? FittingTitleView()
        fitting.text = navigationItem.title
        if navigationItem.titleView !== fitting { navigationItem.titleView = fitting }
    }
}
