import EmbrCore
import UIKit

/// The subtitles on the picture. It never takes a touch, and it stands where its controller puts it.
@MainActor
final class SubtitleView: UIView {
    private(set) var painter = SubtitlePainter(blocks: [], style: SubtitleStyle(), points: 16)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityTraits = [.staticText, .updatesFrequently]
        accessibilityIdentifier = "player.subtitles"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Draws `painter`'s subtitles from now on. A new line fades in over what was there, and nothing moves by itself.
    func show(_ painter: SubtitlePainter) {
        guard painter != self.painter else { return }
        let turns = painter.blocks.map(\.rows) != self.painter.blocks.map(\.rows)
        self.painter = painter
        isAccessibilityElement = !painter.blocks.isEmpty
        accessibilityLabel = painter.blocks.flatMap(\.rows).joined(separator: " ")
        if turns, window != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.12
            layer.add(fade, forKey: "turn")
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        painter.draw(in: bounds)
    }
}
