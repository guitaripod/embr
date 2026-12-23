import UIKit

/// A few words in a capsule over the picture that say what is going on, and what a tap on it does about it.
@MainActor
final class PlayerPill: UIButton {
    struct Content: Equatable {
        var text: String
        var symbol: String
        /// Whether a tap does something.
        var isAction: Bool
        /// From 0 to 1 while something is on its way.
        var progress: Double?
    }

    private struct Room: Equatable {
        let content: Content?
        let width: CGFloat
        let type: UIContentSizeCategory
    }

    /// The clear edge over and under the words, on one line and on several.
    private static let edge: (oneLine: CGFloat, lines: CGFloat) = (9, 6)

    private(set) var content: Content?
    private let bar = UIView()
    private var fit: (room: Room, size: CGSize)?

    init() {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = UIColor.black.withAlphaComponent(0.72)
        configuration.baseForegroundColor = .white
        configuration.imagePadding = 7
        configuration.contentInsets = NSDirectionalEdgeInsets(top: Self.edge.oneLine, leading: 14, bottom: Self.edge.oneLine, trailing: 16)
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .semibold), maximumPointSize: 22)
            return attributes
        }
        self.configuration = configuration
        alpha = 0
        isUserInteractionEnabled = false
        clipsToBounds = true
        accessibilityIdentifier = "player.subtitles.state"
        bar.backgroundColor = Theme.accent
        bar.isUserInteractionEnabled = false
        addSubview(bar)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ content: Content?) {
        guard content != self.content else { return }
        let appears = content != nil && self.content == nil
        self.content = content
        if let content {
            configuration?.title = content.text
            configuration?.image = UIImage(systemName: content.symbol)
            configuration?.indicator = menu == nil ? .none : .popup
            bar.isHidden = content.progress == nil
            bar.backgroundColor = Theme.accent
            setNeedsLayout()
        }
        isUserInteractionEnabled = content?.isAction ?? false
        accessibilityTraits = content?.isAction == true ? .button : .staticText
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = content == nil ? 0 : 1
        }
        if appears, let content { UIAccessibility.post(notification: .announcement, argument: content.text) }
    }

    /// The size the pill takes where there are `width` points for it: one line if its words go on one, otherwise as narrow
    /// as they stand on the fewest lines, so that no word is left alone on the last.
    func fitted(in width: CGFloat) -> CGSize {
        let room = Room(content: content, width: width, type: traitCollection.preferredContentSizeCategory)
        if let fit, fit.room == room { return fit.size }
        wrap(false)
        var size = size(within: .greatestFiniteMagnitude)
        if size.width > width {
            wrap(true)
            size = self.size(within: width)
            var narrow = width / 2, wide = width
            while wide - narrow > 4 {
                let middle = ((narrow + wide) / 2).rounded()
                let isTaller = self.size(within: middle).height > size.height
                (narrow, wide) = isTaller ? (middle, wide) : (narrow, middle)
            }
            size = self.size(within: wide)
        }
        fit = (room, size)
        return size
    }

    private func wrap(_ wraps: Bool) {
        configuration?.titleLineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        configuration?.contentInsets.top = wraps ? Self.edge.lines : Self.edge.oneLine
        configuration?.contentInsets.bottom = wraps ? Self.edge.lines : Self.edge.oneLine
    }

    private func size(within width: CGFloat) -> CGSize {
        let size = sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: min(width, size.width.rounded(.up)), height: size.height.rounded(.up))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        let share = content?.progress ?? 0
        bar.frame = CGRect(x: 0, y: bounds.height - 2.5, width: bounds.width * min(1, max(0, share)), height: 2.5)
        bringSubviewToFront(bar)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        content?.isAction == true && bounds.insetBy(dx: -6, dy: -6).contains(point)
    }
}
