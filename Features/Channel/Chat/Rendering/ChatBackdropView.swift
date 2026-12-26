import UIKit
import EmbrCore
import MidgarCore

/// The page a chat style puts behind a chat: its color or gradient, and its pattern drawn faintly over it as one tile
/// repeated, so the chat scrolls over it at no cost. With no style, or a style that keeps the app's page, it is the
/// app's own page color.
final class ChatBackdropView: UIView {
    private let gradient = CAGradientLayer()
    private let patternView = UIView()
    private var shown: ChatStyle?
    private var hasShown = false
    /// How large the pattern is drawn: smaller in a template's thumbnail.
    var tileScale: CGFloat = 1 {
        didSet { if tileScale != oldValue { apply() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = Theme.background
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        layer.addSublayer(gradient)
        patternView.frame = bounds
        patternView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(patternView)
        registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _: UITraitCollection) in self.apply() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows a style's page, melting from the one before over `seconds`.
    func show(_ style: ChatStyle?, over seconds: TimeInterval = 0) {
        guard !hasShown || style != shown else { return }
        if hasShown, seconds > 0 {
            let melt = CATransition()
            melt.type = .fade
            melt.duration = seconds
            melt.preferredFrameRateRange = MidgarFrameRate.motion.range(on: self)
            layer.add(melt, forKey: "melt")
        }
        hasShown = true
        shown = style
        apply()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }

    private func apply() {
        if let page = shown?.page {
            gradient.colors = [page.uiColor.cgColor, (shown?.pageEnd ?? page).uiColor.cgColor]
            gradient.isHidden = false
        } else {
            gradient.isHidden = true
        }
        patternView.backgroundColor = shown.flatMap { style in
            ChatPattern.tile(style, scale: tileScale, displayScale: traitCollection.displayScale).map(UIColor.init(patternImage:))
        }
    }
}

/// One tile of a chat style's pattern, drawn once per pattern, color and size and kept.
@MainActor
enum ChatPattern {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 48
        return cache
    }()

    /// The SF Symbol a symbol pattern repeats.
    nonisolated static func symbol(_ pattern: ChatStyle.Pattern) -> String? {
        switch pattern {
        case .hearts: "heart.fill"
        case .sparkles: "sparkle"
        case .stars: "star.fill"
        case .petals: "camera.macro"
        case .paws: "pawprint.fill"
        case .clouds: "cloud.fill"
        case .hexes: "hexagon"
        case .bolts: "bolt.fill"
        case .flames: "flame.fill"
        case .none, .dots, .grid, .scanlines: nil
        }
    }

    /// The pattern's ink and how strongly it shows: a little stronger on a light page, where pale colors fade.
    private static func ink(for style: ChatStyle) -> UIColor {
        let base = style.patternInk ?? style.readableText ?? style.accent ?? ChatStyle.Ink(0x9146FF)
        let alpha: CGFloat = style.isDark == false ? 0.34 : 0.18
        return base.uiColor.withAlphaComponent(alpha)
    }

    static func tile(_ style: ChatStyle, scale: CGFloat, displayScale: CGFloat) -> UIImage? {
        guard style.pattern != .none else { return nil }
        let color = ink(for: style)
        let key = "\(style.pattern.rawValue)-\(style.patternInk?.rgb ?? 0)-\(style.isDark.map { $0 ? 1 : 0 } ?? 2)-\(scale)-\(displayScale)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = draw(style.pattern, color: color, scale: scale, displayScale: displayScale)
        if let image { cache.setObject(image, forKey: key) }
        return image
    }

    private static func draw(_ pattern: ChatStyle.Pattern, color: UIColor, scale: CGFloat, displayScale: CGFloat) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, displayScale)
        format.opaque = false
        switch pattern {
        case .none:
            return nil
        case .dots:
            let side = 22 * scale
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                color.setFill()
                let dot = 3.2 * scale
                UIBezierPath(ovalIn: CGRect(x: side * 0.25 - dot / 2, y: side * 0.25 - dot / 2, width: dot, height: dot)).fill()
                UIBezierPath(ovalIn: CGRect(x: side * 0.75 - dot / 2, y: side * 0.75 - dot / 2, width: dot, height: dot)).fill()
            }
        case .grid:
            let side = 26 * scale
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
                color.withAlphaComponent(color.cgColor.alpha * 0.9).setFill()
                let line = max(0.5, 0.75 * scale)
                context.fill(CGRect(x: 0, y: 0, width: side, height: line))
                context.fill(CGRect(x: 0, y: 0, width: line, height: side))
            }
        case .scanlines:
            let height = 4 * scale
            return UIGraphicsImageRenderer(size: CGSize(width: 4, height: height), format: format).image { context in
                color.withAlphaComponent(color.cgColor.alpha * 0.55).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 4, height: max(0.5, scale)))
            }
        case .hearts, .sparkles, .stars, .petals, .paws, .clouds, .hexes, .bolts, .flames:
            return symbolTile(pattern, color: color, scale: scale, format: format)
        }
    }

    /// Two of the symbol to a tile, set apart and tipped opposite ways, so the repeat reads as scattered.
    private static func symbolTile(_ pattern: ChatStyle.Pattern, color: UIColor, scale: CGFloat, format: UIGraphicsImageRendererFormat) -> UIImage? {
        guard let name = symbol(pattern) else { return nil }
        let configuration = UIImage.SymbolConfiguration(pointSize: 13 * scale, weight: .semibold)
        guard let glyph = UIImage(systemName: name, withConfiguration: configuration)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return nil }
        let side = 76 * scale
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            for (center, angle) in [(CGPoint(x: side * 0.25, y: side * 0.27), -0.22), (CGPoint(x: side * 0.75, y: side * 0.77), 0.26)] {
                context.cgContext.saveGState()
                context.cgContext.translateBy(x: center.x, y: center.y)
                context.cgContext.rotate(by: angle)
                glyph.draw(in: CGRect(x: -glyph.size.width / 2, y: -glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height))
                context.cgContext.restoreGState()
            }
        }
    }
}
