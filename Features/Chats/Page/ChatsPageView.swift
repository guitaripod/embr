import EmbrCore
import MidgarCore
import UIKit

/// The page of the whole Chats tab, from the top of the screen to its foot, in the style of the chat in front. A new
/// style pours over the old one from wherever the viewer touched: a circle with a soft, glowing rim that grows until it
/// has covered the tab, under the bars and the capsules. The messages of the chat before go under with their page, and
/// those of the chat now in front come up with theirs. Under Reduce Motion the pages cross-fade.
final class ChatsPageView: UIView {
    /// How long a new page takes to cover the old one.
    static let pour: TimeInterval = 0.6
    /// When it reaches the bars at the top and at the foot, which turn as it passes under them.
    static let reachesTop: TimeInterval = 0.05
    static let reachesFoot: TimeInterval = 0.2
    /// Where the solid part of the circle ends and its soft rim begins.
    private static let solid = 0.8
    /// How far past the farthest corner the circle grows, so its slow end is out of sight.
    private static let beyond = 1.25
    private static let timing = CAMediaTimingFunction(controlPoints: 0.32, 0.4, 0.3, 1)

    /// A page on its way over the tab: where from, how far it grows and when it began.
    private struct Pouring {
        let origin: CGPoint
        let radius: CGFloat
        let start: CFTimeInterval
    }

    private(set) var style: ChatStyle?
    private var pouring: Pouring?
    private var backdrops: [ChatBackdropView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        add(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrops.forEach { $0.frame = bounds }
    }

    /// Wears a style, poured from `origin` in the page's own coordinates over `before`, a picture of the messages it
    /// takes away. Returns whether the page changes.
    @discardableResult
    func show(_ next: ChatStyle?, from origin: CGPoint?, over before: UIView? = nil, animated: Bool) -> Bool {
        defer { style = next }
        guard Self.differs(style, next) else { return false }
        guard animated, window != nil, bounds.width > 0 else {
            backdrops.dropLast().forEach { $0.removeFromSuperview() }
            backdrops = backdrops.suffix(1)
            backdrops.last?.layer.mask = nil
            backdrops.last?.show(next)
            pouring = nil
            return true
        }
        if let before { addSubview(before) }
        let incoming = add(next)
        if Motion.reduced {
            before?.removeFromSuperview()
            fade(in: incoming)
        } else {
            pour(incoming, from: origin ?? CGPoint(x: bounds.midX, y: bounds.minY), over: before, rim: next?.accent?.uiColor ?? Theme.accent)
        }
        return true
    }

    /// Whether two styles put a different page behind the chat; their names, letters and the rest do not count.
    static func differs(_ one: ChatStyle?, _ other: ChatStyle?) -> Bool {
        let parts = { (style: ChatStyle?) in
            [style?.page, style?.pageEnd, style?.pattern == ChatStyle.Pattern.none ? nil : style?.patternInk]
        }
        return parts(one) != parts(other) || (one?.pattern ?? .none) != (other?.pattern ?? .none)
    }

    @discardableResult
    private func add(_ style: ChatStyle?) -> ChatBackdropView {
        let backdrop = ChatBackdropView(frame: bounds)
        backdrop.show(style)
        addSubview(backdrop)
        backdrops.append(backdrop)
        return backdrop
    }

    /// Takes away every page under one that has covered them.
    private func settle(_ backdrop: ChatBackdropView) {
        backdrop.layer.mask = nil
        if backdrop === backdrops.last { pouring = nil }
        guard let index = backdrops.firstIndex(of: backdrop) else { return }
        backdrops[..<index].forEach { $0.removeFromSuperview() }
        backdrops.removeFirst(index)
    }

    private func fade(in backdrop: ChatBackdropView) {
        backdrop.alpha = 0
        UIView.animate(withDuration: 0.3) {
            backdrop.alpha = 1
        } completion: { [weak self] _ in
            self?.settle(backdrop)
        }
    }

    private func pour(_ backdrop: ChatBackdropView, from origin: CGPoint, over before: UIView?, rim color: UIColor) {
        let far = [CGPoint.zero, CGPoint(x: bounds.maxX, y: 0), CGPoint(x: 0, y: bounds.maxY), CGPoint(x: bounds.maxX, y: bounds.maxY)]
            .map { hypot($0.x - origin.x, $0.y - origin.y) }.max() ?? bounds.height
        let radius = far / Self.solid * Self.beyond
        let mask = Self.hole(radius: radius, at: origin)
        backdrop.layer.mask = mask
        let rim = Self.circle(radius: radius, at: origin)
        rim.colors = [0, 0.1, 0.5, 0.14, 0].map { color.withAlphaComponent($0).cgColor }
        rim.locations = [0.5, 0.76, 0.88, 0.95, 1]
        layer.addSublayer(rim)

        let pouring = Pouring(origin: origin, radius: radius, start: CACurrentMediaTime())
        self.pouring = pouring
        let grow = growth(since: pouring.start)
        let dim = CAKeyframeAnimation(keyPath: "opacity")
        dim.values = [0, 1, 1, 0]
        dim.keyTimes = [0, 0.08, 0.35, 1]
        dim.duration = Self.pour
        dim.preferredFrameRateRange = MidgarFrameRate.motion.range(on: self)
        rim.opacity = 0
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak backdrop, weak rim, weak before] in
            MainActor.assumeIsolated {
                rim?.removeFromSuperlayer()
                before?.removeFromSuperview()
                if let backdrop { self?.settle(backdrop) }
            }
        }
        mask.add(grow, forKey: "pour")
        rim.add(grow, forKey: "pour")
        rim.add(dim, forKey: "dim")
        CATransaction.commit()
    }

    /// Brings the messages of the page that is pouring up inside its circle. They are built while it is already on its
    /// way, so nothing the viewer sees waits for them.
    func bring(_ messages: UIView) {
        guard let pouring, CACurrentMediaTime() < pouring.start + Self.pour else { return }
        let lift = Self.hole(radius: pouring.radius, at: convert(pouring.origin, to: messages))
        messages.layer.mask = lift
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak messages, weak lift] in
            MainActor.assumeIsolated {
                if let messages, messages.layer.mask === lift { messages.layer.mask = nil }
            }
        }
        lift.add(growth(since: pouring.start), forKey: "pour")
        CATransaction.commit()
    }

    private func growth(since start: CFTimeInterval) -> CABasicAnimation {
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.02
        grow.toValue = 1
        grow.beginTime = start
        grow.duration = Self.pour
        grow.fillMode = .backwards
        grow.timingFunction = Self.timing
        grow.preferredFrameRateRange = MidgarFrameRate.motion.range(on: self)
        return grow
    }

    /// A circle to look through, solid but for its soft rim.
    private static func hole(radius: CGFloat, at center: CGPoint) -> CAGradientLayer {
        let mask = circle(radius: radius, at: center)
        mask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        mask.locations = [0, NSNumber(value: solid), 1]
        return mask
    }

    private static func circle(radius: CGFloat, at center: CGPoint) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.type = .radial
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 1)
        layer.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        layer.position = center
        return layer
    }
}

/// The page again, over the first few points of the chat and thinning out downward, so messages melt away under the
/// names instead of being cut off by them. It is a strip of the page itself, in place, pattern and all.
final class ChatsEdgeView: UIView {
    static let height: CGFloat = 18
    private let backdrop = ChatBackdropView()
    private let thinning = CAGradientLayer()
    private var page: CGRect = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        addSubview(backdrop)
        thinning.colors = [1, 1, 0.5, 0.12, 0].map { UIColor.black.withAlphaComponent($0).cgColor }
        thinning.locations = [0, 0.12, 0.5, 0.8, 1]
        layer.mask = thinning
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Lies over the page at `frame`, both in the coordinates of the view that holds them.
    func lie(at place: CGRect, over whole: CGRect) {
        if frame != place { frame = place }
        page = whole
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = CGRect(x: page.minX - frame.minX, y: page.minY - frame.minY, width: page.width, height: page.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thinning.frame = bounds
        CATransaction.commit()
    }

    /// Takes the page's new style, out of the way while it pours.
    func show(_ style: ChatStyle?, animated: Bool) {
        backdrop.show(style)
        guard animated else { return }
        alpha = 0
        UIView.animate(withDuration: 0.25, delay: ChatsPageView.pour * 0.6) { self.alpha = 1 }
    }
}
