import UIKit

extension UITraitCollection {
    /// Whether the reader's letters are so large that two things side by side on a phone leave each other too little room, so
    /// that a page sets one under the other.
    var stacksRows: Bool {
        #if os(tvOS)
        false
        #else
        horizontalSizeClass != .regular && preferredContentSizeCategory >= .extraExtraLarge
        #endif
    }
}

extension UIView {
    /// Neither stretched nor squeezed by the row it stands in. An icon that only hugs is squeezed to nothing in the row's
    /// first layout pass, and the wrapping text beside it keeps the wider room it had then, so its last words are cut.
    func keepOwnWidth() {
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }
}

extension UIStackView {
    /// Takes a view over from wherever it stood, to its end or to a place of its own. One that is here already stays put. The
    /// view leaves its old place first, since UIKit counts one from a stack inside this one as here already: it lists it and
    /// leaves it where it was.
    func adopt(_ view: UIView, at index: Int? = nil) {
        guard view.superview !== self else { return }
        view.removeFromSuperview()
        insertArrangedSubview(view, at: index ?? arrangedSubviews.count)
    }
}

extension CGSize {
    /// A card's size with the reader's letters taken into account: up to a third larger, so that the name under its picture has
    /// the room to stay whole.
    func grown(with style: UIFont.TextStyle, most: CGFloat = 1.35) -> CGSize {
        let factor = min(max(UIFontMetrics(forTextStyle: style).scaledValue(for: 100) / 100, 1), most)
        return CGSize(width: (width * factor).rounded(), height: (height * factor).rounded())
    }
}
