import UIKit

/// The picture subtitles are tried on: an evening sky over dark hills, bright and dark enough at both ends to judge
/// whether words can be read there.
final class SubtitleScene: UIView {
    private let sky = CAGradientLayer()
    private let sun = CAShapeLayer()
    private let hills = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        sky.colors = [Self.night, Self.dusk, Self.glow].map(\.cgColor)
        sky.locations = [0, 0.55, 1]
        sun.fillColor = Self.light.cgColor
        hills.fillColor = Self.ground.cgColor
        for part in [sky, sun, hills] { layer.addSublayer(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sky.frame = bounds
        sun.path = Self.sun(in: bounds).cgPath
        hills.path = Self.hills(in: bounds).cgPath
        CATransaction.commit()
    }

    /// The same picture as an image, for a small card.
    static func draw(in bounds: CGRect, of context: CGContext) {
        let colors = [night, dusk, glow].map(\.cgColor) as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]) {
            context.drawLinearGradient(gradient, start: bounds.origin, end: CGPoint(x: bounds.minX, y: bounds.maxY), options: [])
        }
        light.setFill()
        sun(in: bounds).fill()
        ground.setFill()
        hills(in: bounds).fill()
    }

    private static func sun(in bounds: CGRect) -> UIBezierPath {
        let radius = bounds.height * 0.19
        return UIBezierPath(ovalIn: CGRect(x: bounds.minX + bounds.width * 0.7 - radius, y: bounds.maxY - bounds.height * 0.44 - radius, width: radius * 2, height: radius * 2))
    }

    private static func hills(in bounds: CGRect) -> UIBezierPath {
        let path = UIBezierPath()
        let point = { (x: CGFloat, y: CGFloat) in CGPoint(x: bounds.minX + bounds.width * x, y: bounds.minY + bounds.height * y) }
        path.move(to: point(0, 1))
        path.addLine(to: point(0, 0.74))
        path.addCurve(to: point(0.46, 0.82), controlPoint1: point(0.16, 0.6), controlPoint2: point(0.3, 0.88))
        path.addCurve(to: point(1, 0.68), controlPoint1: point(0.64, 0.74), controlPoint2: point(0.82, 0.52))
        path.addLine(to: point(1, 1))
        path.close()
        return path
    }

    private static let night = UIColor(red: 0.10, green: 0.08, blue: 0.27, alpha: 1)
    private static let dusk = UIColor(red: 0.49, green: 0.24, blue: 0.45, alpha: 1)
    private static let glow = UIColor(red: 1, green: 0.62, blue: 0.38, alpha: 1)
    private static let light = UIColor(red: 1, green: 0.89, blue: 0.68, alpha: 1)
    private static let ground = UIColor(red: 0.07, green: 0.05, blue: 0.13, alpha: 1)
}
