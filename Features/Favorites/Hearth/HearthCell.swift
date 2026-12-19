import UIKit

/// Holds the page's one ``HearthView`` in the list. The cell sits behind its neighbours and the pull-to-refresh
/// spinner and never clips, so the fire can reach up behind the navigation bar.
@MainActor
final class HearthCell: UICollectionViewCell {
    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        contentView.clipsToBounds = false
        layer.zPosition = -1
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func host(_ hearth: HearthView) {
        guard hearth.superview !== contentView else { return }
        hearth.removeFromSuperview()
        hearth.frame = contentView.bounds
        hearth.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(hearth)
        accessibilityElements = [hearth]
    }
}
