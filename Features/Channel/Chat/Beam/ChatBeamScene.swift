import EmbrCore
import Foundation
import Metal
import MidgarStage
import QuartzCore

/// One chat beam frame. The main thread hands it the beam's look and the chat's arrivals under a lock; everything else,
/// the flow of the beam, its lift and its sparks, is worked out on the stage's thread from the stage's clock.
final class ChatBeamScene: MidgarStageScene, @unchecked Sendable {
    nonisolated struct Look: Sendable, Equatable {
        var beam: ChatBeam
        var colors: [SIMD3<Float>]
        var dark: Bool
    }

    private let parts: ChatBeamRenderer.Parts
    private let lock = NSLock()
    private var look: Look
    private var energy = ChatBeamEnergy(seed: UInt64.random(in: 1...UInt64.max))
    private var pendingMessages = 0
    private var pendingSurge = false
    private var phase: Double = 0
    private var lastTime: Double?
    private var fadeStart: Double?
    private var still: Bool
    private var lowPower: Bool

    /// How long the beam takes to rise into view.
    private static let fadeIn: Double = 0.45
    /// The phase a still beam is drawn at, chosen for a full, even beam in every form.
    private static let stillPhase: Double = 7.3

    init(parts: ChatBeamRenderer.Parts, look: Look, still: Bool, lowPower: Bool) {
        self.parts = parts
        self.look = look
        self.still = still
        self.lowPower = lowPower
    }

    func setLook(_ next: Look) {
        lock.withLock { look = next }
    }

    func setStill(_ value: Bool, lowPower power: Bool) {
        lock.withLock {
            still = value
            lowPower = power
        }
    }

    /// Notes messages that just reached the chat; they lift the beam on its next frame.
    func note(messages count: Int) {
        guard count > 0 else { return }
        lock.withLock { pendingMessages += count }
    }

    func surge() {
        lock.withLock { pendingSurge = true }
    }

    func isAtRest(at time: Double) -> Bool {
        lock.withLock { still }
    }

    func pace(at time: Double) -> MidgarStagePace {
        lock.withLock { still || lowPower ? .rest : .calm }
    }

    func phase(at time: Double) -> String {
        lock.withLock { still ? "still" : "flowing" }
    }

    func draw(_ tick: MidgarStageTick, to drawable: CAMetalDrawable) {
        guard drawable.texture.width > 0, drawable.texture.height > 0,
              let buffer = parts.queue.makeCommandBuffer() else { return }
        let frame = advance(to: tick.time)
        var uniforms = ChatBeamUniforms()
        let width = Float(drawable.texture.width)
        let height = Float(drawable.texture.height)
        uniforms.viewport = SIMD4(width, height, Float(frame.scale), frame.look.dark ? 1 : 0)
        uniforms.timing = SIMD4(Float(frame.phase), Float(frame.level), Float(frame.surgeAge ?? -1), frame.look.beam.form.shaderIndex)
        uniforms.look = SIMD4(Float(frame.look.beam.brightness), Float(ChatMetrics.beamHeight * frame.look.beam.height), Float(frame.fade), frame.isStill ? 1 : 0)
        let colors = frame.look.colors + Array(repeating: SIMD3<Float>(1, 1, 1), count: max(0, 3 - frame.look.colors.count))
        uniforms.color0 = SIMD4(colors[0], 1)
        uniforms.color1 = SIMD4(colors[1], 1)
        uniforms.color2 = SIMD4(colors[2], 1)
        var sparks = frame.sparks
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            buffer.commit()
            return
        }
        encoder.setRenderPipelineState(parts.pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ChatBeamUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&sparks, length: MemoryLayout<SIMD4<Float>>.stride * sparks.count, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    private struct Frame {
        var look: Look
        var phase: Double
        var level: Double
        var surgeAge: Double?
        var sparks: [SIMD4<Float>]
        var fade: Double
        var isStill: Bool
        var scale: Double
    }

    /// Moves the beam to `time`: the phase runs at the beam's own speed, so a change of speed never jumps it, and the
    /// arrivals noted since the last frame join the energy at this frame's time.
    private func advance(to time: Double) -> Frame {
        lock.lock()
        defer { lock.unlock() }
        let elapsed = lastTime.map { min(max(time - $0, 0), 0.1) } ?? 0
        lastTime = time
        if fadeStart == nil { fadeStart = time }
        if still {
            phase = Self.stillPhase
            pendingMessages = 0
            pendingSurge = false
        } else {
            phase += elapsed * look.beam.speed
            if look.beam.reacts {
                if pendingMessages > 0 { energy.note(messages: pendingMessages, at: time) }
                if pendingSurge { energy.surge(at: time) }
            }
            pendingMessages = 0
            pendingSurge = false
        }
        let reacting = look.beam.reacts && !still
        var sparks = Array(repeating: SIMD4<Float>(0, 0, 0, 0), count: ChatBeamRenderer.sparkSlots)
        if reacting {
            let width = Double(widthInPoints)
            for (index, spark) in energy.liveSparks(at: time).suffix(ChatBeamRenderer.sparkSlots).enumerated() {
                sparks[index] = SIMD4(Float(spark.position * width), Float(time - spark.born), Float(spark.strength), 1)
            }
        }
        let fade = still ? 1 : min(1, (time - (fadeStart ?? time)) / Self.fadeIn)
        return Frame(
            look: look,
            phase: phase,
            level: reacting ? energy.level(at: time) : 0,
            surgeAge: reacting ? energy.surgeAge(at: time) : nil,
            sparks: sparks,
            fade: 1 - pow(1 - fade, 3),
            isStill: still,
            scale: scale
        )
    }

    private var scale: Double = 3
    private var widthInPoints: Double = 390

    /// The beam's size in points and the screen's scale, which the shader works in so a beam is the same on every
    /// screen.
    func setGeometry(widthInPoints width: Double, scale: Double) {
        lock.withLock {
            widthInPoints = width
            self.scale = scale
        }
    }
}
