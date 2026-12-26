import Foundation
import Metal
import MidgarCore
import MidgarStage
import QuartzCore

enum ClipGateMode: Sendable {
    case open
    case close
}

/// One clip-gate frame: a vertical aperture drawn over the live feed, with black on the closed side and light on the
/// seam.
///
/// The scene starts life waiting on the seam while the window turns; `start()` begins the movement and
/// `allowFade()` lets a closed gate lift away once the room underneath has settled. It draws on the stage's own
/// thread and takes a lock only around those signals and its small clock.
final class ClipGateScene: MidgarStageScene, @unchecked Sendable {
    private struct Frame {
        var progress: Float
        var alpha: Float
    }

    private let mode: ClipGateMode
    private let parts: ClipGateRenderer.Parts
    private let accent: SIMD3<Float>
    private let lowPower: Bool
    private let onFirstFrame: (@Sendable () -> Void)?
    private let onGateShut: (@Sendable () -> Void)?
    private let onFinished: (@Sendable () -> Void)?

    private let lock = NSLock()
    private var startRequested = false
    private var isUncovered: Bool
    private var drewStart = false
    private var fadeRequested = false
    private var startedAt: Double?
    private var fadeStartedAt: Double?
    private var didShut = false
    private var didFinish = false
    private var paceHint = MidgarStagePace.full

    private static let openDuration: Double = 0.34
    private static let openIgnition: Double = 0.02
    private static let closeDuration: Double = 0.28
    private static let fadeDuration: Double = 0.16

    init(
        mode: ClipGateMode,
        parts: ClipGateRenderer.Parts,
        accent: SIMD3<Float>,
        onFirstFrame: (@Sendable () -> Void)? = nil,
        onGateShut: (@Sendable () -> Void)? = nil,
        onFinished: (@Sendable () -> Void)? = nil
    ) {
        self.mode = mode
        isUncovered = mode == .close
        self.parts = parts
        self.accent = accent
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        self.onFirstFrame = onFirstFrame
        self.onGateShut = onGateShut
        self.onFinished = onFinished
    }

    func start() {
        lock.withLock { startRequested = true }
    }

    /// Lets an opening gate move, once what stood in front of it is gone. It waits at its first frame until then: most of
    /// the opening is over in an eighth of a second, and would be over unseen behind a cover the main thread is slow to
    /// take away.
    func uncover() {
        lock.withLock { isUncovered = true }
    }

    func allowFade() {
        lock.withLock { fadeRequested = true }
    }

    func pace(at time: Double) -> MidgarStagePace {
        let pace = lock.withLock { paceHint }
        guard pace == .full, lowPower else { return pace }
        return .calm
    }

    func isAtRest(at time: Double) -> Bool {
        lock.withLock { paceHint == .rest }
    }

    func phase(at time: Double) -> String {
        let started = lock.withLock { startedAt != nil }
        guard started else { return "clips gate waiting" }
        return mode == .open ? "clips gate opening" : "clips gate closing"
    }

    func draw(_ tick: MidgarStageTick, to drawable: CAMetalDrawable) {
        let frame = advance(to: tick.time)
        guard drawable.texture.width > 0, drawable.texture.height > 0,
              let buffer = parts.queue.makeCommandBuffer() else { return }
        var uniforms = ClipGateUniforms()
        let width = Float(drawable.texture.width)
        let height = Float(drawable.texture.height)
        uniforms.viewport = SIMD4(width, height, 1 / max(width, 1), 1 / max(height, 1))
        uniforms.timing = SIMD4(
            frame.progress,
            Float(tick.time.truncatingRemainder(dividingBy: 3600)),
            mode == .open ? 0 : 1,
            frame.alpha
        )
        uniforms.look = SIMD4(accent.x, accent.y, accent.z, lowPower ? 0.8 : 1)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            buffer.commit()
            return
        }
        encoder.setRenderPipelineState(parts.pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ClipGateUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    /// Moves the gate to `time`, returning the frame to draw. Nothing waits on the main thread here: the clock is the
    /// display's, and `start()` and `allowFade()` only flip a flag under the same lock.
    private func advance(to time: Double) -> Frame {
        var first = false
        var shut = false
        var finished = false
        var frame = Frame(progress: 0, alpha: 1)
        lock.lock()
        if startRequested, !drewStart {
            drewStart = true
            first = true
        }
        if startRequested, isUncovered, startedAt == nil {
            startedAt = time
        }
        guard let startedAt else {
            paceHint = startRequested ? .full : .calm
            lock.unlock()
            if first { reportFirstFrame() }
            return frame
        }
        let elapsed = max(time - startedAt, 0)
        if mode == .open {
            let raw = min(max((elapsed - Self.openIgnition) / (Self.openDuration - Self.openIgnition), 0), 1)
            let progress = Self.easeOutQuint(raw)
            frame.progress = Float(progress)
            frame.alpha = 1
            paceHint = .full
            if raw >= 1, !didFinish {
                didFinish = true
                finished = true
            }
        } else {
            let raw = min(max(elapsed / Self.closeDuration, 0), 1)
            let progress = Self.easeOutQuart(raw)
            frame.progress = Float(progress)
            paceHint = .full
            if raw >= 1 {
                if !didShut {
                    didShut = true
                    shut = true
                }
                if fadeRequested {
                    if fadeStartedAt == nil { fadeStartedAt = time }
                    let fade = min(max((time - (fadeStartedAt ?? time)) / Self.fadeDuration, 0), 1)
                    frame.alpha = Float(1 - Self.easeInOutCubic(fade))
                    paceHint = .full
                    if fade >= 1, !didFinish {
                        didFinish = true
                        finished = true
                    }
                } else {
                    frame.alpha = 1
                    paceHint = .calm
                }
            }
        }
        lock.unlock()
        if first { reportFirstFrame() }
        if shut { DispatchQueue.main.async { self.onGateShut?() } }
        if finished { DispatchQueue.main.async { self.onFinished?() } }
        return frame
    }

    private func reportFirstFrame() {
        MidgarLog.info("clip gate \(mode == .open ? "opening" : "closing") first frame", category: .ui)
        DispatchQueue.main.async { self.onFirstFrame?() }
    }

    private static func easeOutQuint(_ value: Double) -> Double {
        1 - pow(1 - min(max(value, 0), 1), 5)
    }

    private static func easeOutQuart(_ value: Double) -> Double {
        1 - pow(1 - min(max(value, 0), 1), 4)
    }

    private static func easeInOutCubic(_ value: Double) -> Double {
        let clamped = min(max(value, 0), 1)
        return clamped < 0.5
            ? 4 * clamped * clamped * clamped
            : 1 - pow(-2 * clamped + 2, 3) / 2
    }
}
