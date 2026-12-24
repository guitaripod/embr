import UIKit

extension UISegmentedControl {
    /// Every segment as wide as its own word asks, where the system's equal shares cut the longest one.
    convenience init(words: [String]) {
        self.init(items: words)
        apportionsSegmentWidthsByContent = true
    }
}
