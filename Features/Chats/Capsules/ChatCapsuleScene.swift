import EmbrCore
import Foundation
import Metal
import MidgarStage
import QuartzCore

/// One capsule as the main thread wants it; the scene moves what is on screen toward it.
nonisolated struct ChatCapsuleFigure: Sendable, Equatable {
    var id: String
    /// Its place on the stage, in points.
    var frame: CGRect
    var capsule: ChatCapsule
    var paint: ChatStyle.CapsulePaint
    var isSelected: Bool
    var isPressed = false
    var isDark: Bool
    var fill: Double = ChatCapsule.fill(unread: 0)
}

/// Every capsule with an effect in one pass, a quad each. Being picked, pressed, filled or repainted is eased on the
/// stage's own thread, so a capsule never jumps from one look to the next.
final class ChatCapsuleScene: MidgarStageScene, @unchecked Sendable {
    /// What a capsule looks like at this frame, on its way to its figure.
    private struct Shown {
        var selected: Double
        var pressed: Double
        var fill: Double
        var arrived: Double = 0
        var effect: ChatCapsule.Effect
        var fillInk: SIMD3<Double>
        var colors: [SIMD3<Double>]
        var energy: ChatBeamEnergy
        var lastArrival: Double?
    }

    private let parts: ChatCapsuleRenderer.Parts
    private let lock = NSLock()
    private var figures: [ChatCapsuleFigure] = []
    private var shown: [String: Shown] = [:]
    private var arrivals: [String: Int] = [:]
    private var visible: ClosedRange<Double> = 0...10_000
    private var scale: Double = 3
    private var still: Bool
    private var lowPower: Bool
    private var clock: Double = 0
    private var lastTime: Double?

    /// The moment a still capsule is drawn at.
    private static let stillClock: Double = 11.4

    init(parts: ChatCapsuleRenderer.Parts, still: Bool, lowPower: Bool) {
        self.parts = parts
        self.still = still
        self.lowPower = lowPower
    }

    func show(_ next: [ChatCapsuleFigure], scale: Double) {
        lock.withLock {
            figures = next
            self.scale = scale
            let ids = Set(next.map(\.id))
            shown = shown.filter { ids.contains($0.key) }
        }
    }

    func setVisible(_ range: ClosedRange<Double>) {
        lock.withLock { visible = range }
    }

    func setStill(_ value: Bool, lowPower power: Bool) {
        lock.withLock {
            still = value
            lowPower = power
        }
    }

    /// Notes messages that just reached a chat; its capsule rings and livens up.
    func note(messages count: Int, in id: String) {
        lock.withLock { arrivals[id, default: 0] += count }
    }

    func isAtRest(at time: Double) -> Bool {
        lock.withLock { still }
    }

    func pace(at time: Double) -> MidgarStagePace {
        lock.withLock { still || lowPower ? .rest : .calm }
    }

    func phase(at time: Double) -> String {
        lock.withLock { still ? "still" : "playing" }
    }

    func draw(_ tick: MidgarStageTick, to drawable: CAMetalDrawable) {
        guard let buffer = parts.queue.makeCommandBuffer() else { return }
        var (instances, uniforms) = advance(to: tick.time)
        uniforms.viewport.x = Float(drawable.texture.width)
        uniforms.viewport.y = Float(drawable.texture.height)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            buffer.commit()
            return
        }
        if !instances.isEmpty {
            encoder.setRenderPipelineState(parts.pipeline)
            let length = MemoryLayout<ChatCapsuleStageUniforms>.stride
            encoder.setVertexBytes(&uniforms, length: length, index: 0)
            encoder.setFragmentBytes(&uniforms, length: length, index: 0)
            let size = MemoryLayout<ChatCapsuleInstance>.stride * instances.count
            encoder.setVertexBytes(&instances, length: size, index: 1)
            encoder.setFragmentBytes(&instances, length: size, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: instances.count)
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    /// Metal takes at most 4 KB of bytes set in place: more capsules than fit are never in sight at once.
    private static let most = 4096 / MemoryLayout<ChatCapsuleInstance>.stride

    private func advance(to time: Double) -> ([ChatCapsuleInstance], ChatCapsuleStageUniforms) {
        lock.lock()
        defer { lock.unlock() }
        let elapsed = lastTime.map { min(max(time - $0, 0), 0.1) } ?? 0
        lastTime = time
        clock = still ? Self.stillClock : clock + elapsed
        var instances: [ChatCapsuleInstance] = []
        for figure in figures {
            let shown = move(figure, by: elapsed, at: time)
            guard figure.frame.maxX >= visible.lowerBound, figure.frame.minX <= visible.upperBound, instances.count < Self.most else { continue }
            instances.append(instance(figure, shown, at: time))
        }
        arrivals.removeAll(keepingCapacity: true)
        var uniforms = ChatCapsuleStageUniforms()
        uniforms.viewport = SIMD4(0, 0, Float(scale), Float(clock))
        return (instances, uniforms)
    }

    private func move(_ figure: ChatCapsuleFigure, by elapsed: Double, at time: Double) -> Shown {
        let paint = figure.paint
        let fillInk = Self.vector(figure.isSelected ? paint.selectedFill : paint.fill)
        let colors = (figure.isSelected ? paint.selectedColors : paint.colors).map(Self.vector)
        let selected = figure.isSelected ? 1.0 : 0.0
        guard var now = shown[figure.id] else {
            let first = Shown(
                selected: selected, pressed: 0, fill: figure.fill, arrived: still ? 1 : 0, effect: figure.capsule.effect,
                fillInk: fillInk, colors: colors, energy: ChatBeamEnergy(seed: UInt64(ChatStyle.stableIndex(figure.id, count: 1 << 30)) + 1)
            )
            shown[figure.id] = first
            return first
        }
        let ease = still ? 1 : 1 - exp(-elapsed * 11)
        let quick = still ? 1 : 1 - exp(-elapsed * 26)
        if now.effect != figure.capsule.effect {
            now.effect = figure.capsule.effect
            now.arrived = still ? 1 : 0
        }
        now.selected += (selected - now.selected) * ease
        now.pressed += ((figure.isPressed ? 1 : 0) - now.pressed) * quick
        now.fill += (figure.fill - now.fill) * (still ? 1 : 1 - exp(-elapsed * 3))
        now.arrived += (1 - now.arrived) * (still ? 1 : 1 - exp(-elapsed * 6))
        now.fillInk += (fillInk - now.fillInk) * ease
        for index in now.colors.indices where index < colors.count {
            now.colors[index] += (colors[index] - now.colors[index]) * ease
        }
        if let count = arrivals[figure.id], !still {
            now.energy.note(messages: count, at: time)
            if now.lastArrival.map({ time - $0 > 0.5 }) ?? true { now.lastArrival = time }
        }
        shown[figure.id] = now
        return now
    }

    private func instance(_ figure: ChatCapsuleFigure, _ now: Shown, at time: Double) -> ChatCapsuleInstance {
        var instance = ChatCapsuleInstance()
        let frame = figure.frame
        instance.rect = SIMD4(Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
        let age = still ? nil : now.lastArrival.map { time - $0 }
        instance.state = SIMD4(Float(now.selected), still ? 0 : Float(now.energy.level(at: time)), Float(now.fill), Float(age ?? -1))
        let seed = Double(ChatStyle.stableIndex(figure.id, count: 997)) / 997
        instance.look = SIMD4(figure.capsule.effect.shaderIndex, Float(figure.capsule.strength.amount), Float(seed), figure.isDark ? 1 : 0)
        instance.base = SIMD4(SIMD3<Float>(now.fillInk), Float(now.pressed))
        let colors = now.colors.map(SIMD3<Float>.init)
        instance.edge = SIMD4(colors[0], 0.3 * Float(1 - now.selected))
        instance.color0 = SIMD4(colors[0], Float(now.arrived))
        instance.color1 = SIMD4(colors[1], figure.paint.selectedText.luminance > 0.5 ? 1 : 0)
        instance.color2 = SIMD4(colors[2], 1)
        return instance
    }

    private static func vector(_ ink: ChatStyle.Ink) -> SIMD3<Double> {
        SIMD3(ink.red, ink.green, ink.blue)
    }
}
