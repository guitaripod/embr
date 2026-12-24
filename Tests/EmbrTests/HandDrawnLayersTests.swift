import EmbrCore
import Testing
import UIKit

@testable import Embr

/// Rings and shades drawn on layers inside a view that a stack or a cell lays out. One pass of layout places them, since a
/// page at rest may never get a second one: a poll's countdown came up without its ring that way, now and then.
@MainActor
struct HandDrawnLayersTests {
    @Test func aPollsClockHasItsRingAfterOneLayout() {
        let clock = EventClockView()
        let page = Self.page(holding: clock)
        page.layoutIfNeeded()
        let widths = Self.layers(CAShapeLayer.self, in: clock).map { $0.path?.boundingBoxOfPath.width.rounded() }
        #expect(widths == [15, 15])
    }

    @Test(arguments: [StudioScale.phone, .pad])
    func theAdClockHasItsRingAfterOneLayout(scale: StudioScale) {
        let clock = StudioAdClockView(scale: scale)
        let page = Self.page(holding: clock)
        page.layoutIfNeeded()
        let widths = Self.layers(CAShapeLayer.self, in: clock).map { $0.path?.boundingBoxOfPath.width.rounded() }
        #expect(widths == Array(repeating: (scale.ring * 0.88).rounded(), count: 2))
    }

    @Test func aGamesPictureIsShadedAllOverAfterEveryLayout() throws {
        let banner = GameBannerCell(frame: CGRect(x: 0, y: 0, width: 343, height: 132))
        let shade = try #require(Self.layers(CAGradientLayer.self, in: banner).first)
        for height: CGFloat in [132, 180, 140] {
            banner.frame.size.height = height
            banner.layoutIfNeeded()
            #expect(shade.frame == CGRect(x: 0, y: 0, width: 343, height: height))
        }
    }

    @Test func aBigMomentGlowsAllOverItsCardAfterEveryLayout() throws {
        let moment = ActivityMomentCell(frame: CGRect(x: 0, y: 0, width: 375, height: 120))
        let glow = try #require(Self.layers(CAGradientLayer.self, in: moment).first)
        for height: CGFloat in [120, 170, 130] {
            moment.frame.size.height = height
            moment.layoutIfNeeded()
            #expect(glow.frame.height == height - 8)
        }
    }

    private static func page(holding view: UIView) -> UIView {
        let page = UIView(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        view.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(view)
        NSLayoutConstraint.activate([view.topAnchor.constraint(equalTo: page.topAnchor), view.leadingAnchor.constraint(equalTo: page.leadingAnchor)])
        return page
    }

    private static func layers<Layer: CALayer>(_ kind: Layer.Type, in view: UIView) -> [Layer] {
        layers(kind, under: view.layer)
    }

    private static func layers<Layer: CALayer>(_ kind: Layer.Type, under layer: CALayer) -> [Layer] {
        (layer.sublayers ?? []).flatMap { [$0 as? Layer].compactMap { $0 } + layers(kind, under: $0) }
    }
}
