import MidgarCore
import MidgarStage
import QuartzCore
import UIKit

/// Runs the Clips gate: the room cutting to black and a seam opening into the feed, and the feed closing to that seam
/// on the way out. The Metal surface is `MidgarStageView`, so the frames come from a `CAMetalDisplayLink` on a thread
/// of its own at a single 120 Hz rate while the app switches rooms underneath.
@MainActor
final class ClipModeTransition: NSObject {
    private final class WeakView: @unchecked Sendable {
        weak var view: UIView?
    }

    private final class Overlay {
        let container: UIView
        let scene: ClipGateScene

        init(container: UIView, scene: ClipGateScene) {
            self.container = container
            self.scene = scene
        }
    }

    private var overlay: Overlay?
    private var completion: (() -> Void)?
    private var pendingSwitch: (() -> Void)?
    private var mode: ClipGateMode?
    private var rotationSettled = false
    private var gateShut = false
    private var didSwitch = false
    private var watchdog: Task<Void, Never>?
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
        waitForRotation: Bool,
        switchRoom: @escaping () -> Void,
        rotate: @escaping () -> Void,
        completion: @escaping () -> Void
    ) {
        Haptics.clipGateOpen()
        guard !Motion.reduced, overlay == nil else {
            switchRoom()
            rotate()
            completion()
            return
        }
        guard let overlay = makeOverlay(.open, in: window, onGateShut: nil) else {
            switchRoom()
            rotate()
            completion()
            return
        }
        self.overlay = overlay
        self.completion = completion
        mode = .open
        rotationSettled = false
        gateShut = false
        didSwitch = false
        began = CACurrentMediaTime()
        MidgarLog.info("clip gate entering, wait for rotation \(waitForRotation)", category: .ui)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.overlay != nil else { return }
            switchRoom()
            rotate()
            if waitForRotation {
                self.armWatchdog()
            } else {
                self.rotationSettled = true
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    self?.overlay?.scene.start()
                }
            }
        }
    }

    func exit(
        in window: UIWindow,
        switchRoom: @escaping () -> Void,
        completion: @escaping () -> Void
    ) {
        Haptics.clipGateClose()
        guard !Motion.reduced, overlay == nil else {
            switchRoom()
            completion()
            return
        }
        guard let overlay = makeOverlay(.close, in: window, onGateShut: { [weak self] in
            Task { @MainActor in self?.gateDidShut() }
        }) else {
            switchRoom()
            completion()
            return
        }
        self.overlay = overlay
        self.completion = completion
        pendingSwitch = switchRoom
        mode = .close
        rotationSettled = true
        gateShut = false
        didSwitch = false
        began = CACurrentMediaTime()
        MidgarLog.info("clip gate leaving", category: .ui)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.overlay != nil else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                self?.overlay?.scene.start()
            }
        }
    }

    func rotationDidSettle() {
        guard overlay != nil else { return }
        watchdog?.cancel()
        watchdog = nil
        guard !rotationSettled else { return }
        rotationSettled = true
        switch mode {
        case .open:
            overlay?.scene.start()
        case .close:
            completeExitIfReady()
        case nil:
            break
        }
    }

    private func gateDidShut() {
        guard mode == .close else { return }
        gateShut = true
        completeExitIfReady()
    }

    private func completeExitIfReady() {
        guard mode == .close, gateShut, rotationSettled, !didSwitch else { return }
        didSwitch = true
        pendingSwitch?()
        pendingSwitch = nil
        overlay?.scene.allowFade()
    }

    private func armWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            self?.rotationDidSettle()
        }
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
        let container = UIView(frame: window.bounds)
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = true
        container.accessibilityViewIsModal = true
        let cover = UIView(frame: container.bounds)
        cover.backgroundColor = .black
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(cover)
        let weakCover = WeakView()
        weakCover.view = cover
        let accent = Self.accentColor()
        let instantSeam: UIView?
        if mode == .open {
            let accentColor = UIColor(
                red: CGFloat(accent.x), green: CGFloat(accent.y), blue: CGFloat(accent.z), alpha: 1)
            let seam = UIView(frame: container.bounds)
            seam.isUserInteractionEnabled = false
            seam.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            let glow = UIView(frame: CGRect(
                x: container.bounds.midX - 6, y: 0, width: 12, height: container.bounds.height))
            glow.backgroundColor = accentColor.withAlphaComponent(0.22)
            glow.layer.cornerRadius = 6
            glow.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleHeight]
            let line = UIView(frame: CGRect(
                x: container.bounds.midX - 1, y: 0, width: 2, height: container.bounds.height))
            line.backgroundColor = UIColor(white: 1, alpha: 0.9)
            line.layer.shadowColor = accentColor.cgColor
            line.layer.shadowOpacity = 0.9
            line.layer.shadowRadius = 12
            line.layer.shadowOffset = .zero
            line.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleHeight]
            seam.addSubview(glow)
            seam.addSubview(line)
            container.addSubview(seam)
            instantSeam = seam
        } else {
            instantSeam = nil
        }
        let weakSeam = WeakView()
        weakSeam.view = instantSeam
        let began = CACurrentMediaTime()
        let scene = ClipGateScene(
            mode: mode,
            parts: parts,
            accent: accent,
            onFirstFrame: {
                Task { @MainActor in
                    weakCover.view?.isHidden = true
                    weakSeam.view?.isHidden = true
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
        watchdog?.cancel()
        watchdog = nil
        rateLink?.invalidate()
        rateLink = nil
        overlay.container.removeFromSuperview()
        self.overlay = nil
        pendingSwitch = nil
        if mode == .open { Haptics.clipGateSettled() }
        mode = nil
        rotationSettled = false
        gateShut = false
        didSwitch = false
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
