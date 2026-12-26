import MidgarCore
import MidgarStage
import QuartzCore
import UIKit

/// Runs the Clips gate: the room cutting to black and a seam opening into the feed, and the feed closing to that seam
/// on the way out. A window that has to turn for the room does so behind the black, never in front of the viewer. The
/// Metal surface is `MidgarStageView`, so the frames come from a `CAMetalDisplayLink` on a thread of its own at a single
/// 120 Hz rate while the app switches rooms underneath.
@MainActor
final class ClipModeTransition: NSObject {
    /// Turns the window for the room about to be shown and returns once it has turned.
    typealias Turn = @MainActor () async -> Void

    private final class WeakView: @unchecked Sendable {
        weak var view: UIView?
    }

    private final class Overlay {
        let container: UIView
        let scene: ClipGateScene?

        init(container: UIView, scene: ClipGateScene?) {
            self.container = container
            self.scene = scene
        }
    }

    private var overlay: Overlay?
    private var completion: (() -> Void)?
    private var behindShutGate: Turn?
    private var mode: ClipGateMode?
    private var rateLink: CADisplayLink?
    private var began: CFTimeInterval = 0

    override init() {
        super.init()
    }

    var isRunning: Bool { overlay != nil }

    static func prepare() {
        ClipGateRenderer.prepare()
        Haptics.prepareClipGate()
    }

    func enter(
        in window: UIWindow,
        turn: Turn?,
        switchRoom: @escaping () -> Void,
        completion: @escaping () -> Void
    ) {
        guard overlay == nil else { return }
        Haptics.clipGateOpen()
        guard !Motion.reduced, let overlay = makeOverlay(.open, in: window, onGateShut: nil) else {
            cross(.open, in: window, turn: turn, switchRoom: switchRoom, completion: completion)
            return
        }
        begin(overlay, mode: .open, completion: completion)
        MidgarLog.info("clip gate entering, turns the window: \(turn != nil)", category: .ui)
        Task {
            if let turn {
                await Self.changesAreShown(in: window)
                await turn()
            }
            switchRoom()
            await Self.changesAreShown(in: window)
            overlay.scene?.start()
        }
    }

    func exit(
        in window: UIWindow,
        turn: Turn?,
        switchRoom: @escaping () -> Void,
        completion: @escaping () -> Void
    ) {
        guard overlay == nil else { return }
        Haptics.clipGateClose()
        guard !Motion.reduced, let overlay = makeOverlay(.close, in: window, onGateShut: { [weak self] in
            Task { @MainActor in self?.gateDidShut() }
        }) else {
            cross(.close, in: window, turn: turn, switchRoom: switchRoom, completion: completion)
            return
        }
        begin(overlay, mode: .close, completion: completion)
        behindShutGate = {
            await turn?()
            switchRoom()
        }
        MidgarLog.info("clip gate leaving, turns the window: \(turn != nil)", category: .ui)
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            overlay.scene?.start()
        }
    }

    /// Has whatever just changed in the window laid out and on the glass before anything else moves. Without it a window
    /// can turn before the black has covered it, and a room is laid out during the opening it should be ready for.
    private static func changesAreShown(in window: UIWindow) async {
        window.layoutIfNeeded()
        CATransaction.flush()
        try? await Task.sleep(for: .milliseconds(34))
    }

    private func begin(_ overlay: Overlay, mode: ClipGateMode, completion: @escaping () -> Void) {
        self.overlay = overlay
        self.mode = mode
        self.completion = completion
        began = CACurrentMediaTime()
    }

    private func gateDidShut() {
        guard let work = behindShutGate, let scene = overlay?.scene else { return }
        behindShutGate = nil
        Task {
            await work()
            scene.allowFade()
        }
    }

    /// Changes rooms without the gate, for a viewer who asked for less motion or a phone that cannot draw it: at once
    /// where the window stays as it is, and behind plain black where it has to turn.
    private func cross(
        _ mode: ClipGateMode,
        in window: UIWindow,
        turn: Turn?,
        switchRoom: @escaping () -> Void,
        completion: @escaping () -> Void
    ) {
        guard let turn else {
            switchRoom()
            completion()
            return
        }
        let container = Self.makeContainer(in: window)
        container.backgroundColor = .black
        window.addSubview(container)
        begin(Overlay(container: container, scene: nil), mode: mode, completion: completion)
        Task {
            await Self.changesAreShown(in: window)
            await turn()
            switchRoom()
            await Self.changesAreShown(in: window)
            UIView.animate(withDuration: 0.2) {
                container.alpha = 0
            } completion: { [weak self] _ in
                self?.finish()
            }
        }
    }

    private static func makeContainer(in window: UIWindow) -> UIView {
        let container = UIView(frame: window.bounds)
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = true
        container.accessibilityViewIsModal = true
        return container
    }

    private func makeOverlay(
        _ mode: ClipGateMode,
        in window: UIWindow,
        onGateShut: (@Sendable () -> Void)?
    ) -> Overlay? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let buildBegan = CACurrentMediaTime()
        guard let parts = try? ClipGateRenderer.Parts.shared(device: device, pixelFormat: ClipGateRenderer.pixelFormat) else {
            return nil
        }
        let buildMS = Int((CACurrentMediaTime() - buildBegan) * 1000)
        if buildMS >= 6 {
            MidgarLog.info("clip gate surface ready in \(buildMS) ms", category: .ui)
        }
        let container = Self.makeContainer(in: window)
        let accent = Self.accentColor()
        let cover = mode == .open ? ClipGateCover(accent: accent) : nil
        let weakCover = WeakView()
        weakCover.view = cover
        let began = CACurrentMediaTime()
        let scene = ClipGateScene(
            mode: mode,
            parts: parts,
            accent: accent,
            onFirstFrame: { [weak self] in
                Task { @MainActor in
                    weakCover.view?.isHidden = true
                    CATransaction.flush()
                    self?.overlay?.scene?.uncover()
                    let ms = Int((CACurrentMediaTime() - began) * 1000)
                    MidgarLog.info("clip gate first frame in \(ms) ms", category: .ui)
                }
            },
            onGateShut: onGateShut,
            onFinished: { [weak self] in
                Task { @MainActor in self?.finish() }
            }
        )
        let stage = MidgarStageView(label: "Clips gate", pixelFormat: ClipGateRenderer.pixelFormat, isOpaque: false) { _, _ in
            scene
        }
        guard stage.isRunning else { return nil }
        stage.frame = container.bounds
        stage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stage.isUserInteractionEnabled = true
        container.addSubview(stage)
        if let cover {
            cover.frame = container.bounds
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(cover)
        }
        window.addSubview(container)
        let link = CADisplayLink(target: self, selector: #selector(rateTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        rateLink = link
        return Overlay(container: container, scene: scene)
    }

    @objc private func rateTick(_: CADisplayLink) {
    }

    private func finish() {
        guard let overlay else { return }
        let elapsed = Int((CACurrentMediaTime() - began) * 1000)
        MidgarLog.info("clip gate \(mode == .open ? "opened" : "closed") in \(elapsed) ms", category: .ui)
        rateLink?.invalidate()
        rateLink = nil
        overlay.container.removeFromSuperview()
        self.overlay = nil
        behindShutGate = nil
        if mode == .open { Haptics.clipGateSettled() }
        mode = nil
        let completion = completion
        self.completion = nil
        completion?()
    }

    private static func accentColor() -> SIMD3<Float> {
        let color = Theme.accent.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var red: CGFloat = 0.62
        var green: CGFloat = 0.36
        var blue: CGFloat = 1
        var alpha: CGFloat = 1
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return SIMD3(Float(red), Float(green), Float(blue))
    }
}

/// What stands in front of the gate until it moves: black at the press, and the seam already lit. The seam crosses the
/// window's long side, which on a phone is one and the same line of the glass whether the window is upright or turned, so
/// the window turns behind it and nothing is seen to move.
final class ClipGateCover: UIView {
    private let glow = UIView()
    private let line = UIView()

    init(accent: SIMD3<Float>) {
        super.init(frame: .zero)
        let color = UIColor(red: CGFloat(accent.x), green: CGFloat(accent.y), blue: CGFloat(accent.z), alpha: 1)
        backgroundColor = .black
        glow.backgroundColor = color.withAlphaComponent(0.22)
        glow.layer.cornerRadius = 6
        line.backgroundColor = UIColor(white: 1, alpha: 0.9)
        line.layer.shadowColor = color.cgColor
        line.layer.shadowOpacity = 0.9
        line.layer.shadowRadius = 12
        line.layer.shadowOffset = .zero
        [glow, line].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        glow.frame = seam(width: 12)
        line.frame = seam(width: 2)
    }

    private func seam(width: CGFloat) -> CGRect {
        let upright = bounds.height > bounds.width && !OrientationCoordinator.usesTabletLayout(for: bounds.size)
        return upright
            ? CGRect(x: 0, y: bounds.midY - width / 2, width: bounds.width, height: width)
            : CGRect(x: bounds.midX - width / 2, y: 0, width: width, height: bounds.height)
    }
}
