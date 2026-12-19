import EmbrCore
import Foundation
import Metal
import MidgarCore
import MidgarStage
import QuartzCore

/// How the hearth is drawn this moment, handed over from the main thread.
struct HearthLook: Sendable, Equatable {
    /// Points of the stage above the field, behind the navigation bar.
    var rise: Double = 0
    var scale: Double = 3
    var isLight = false
    var accent = SIMD3<Float>(0.569, 0.275, 1.0)
    var reducedMotion = false
    var lowPower = false
}

/// A label's picture and its size in points.
struct HearthLabelArt: @unchecked Sendable {
    let texture: MTLTexture
    let size: SIMD2<Double>
}

/// The Favorites hearth on the stage's own thread: it moves a ``HearthField`` on by each frame's time and draws it.
/// The main thread hands it favorites, pictures, touches and the look through small locked calls, and reads back
/// where each favorite is for hit testing and VoiceOver; nothing here waits on the main thread.
final class HearthScene: MidgarStageScene, @unchecked Sendable {
    private let parts: HearthRenderer.Parts
    private let lock = NSLock()
    private var field: HearthField
    private var look = HearthLook()
    private var pictures: [String: MTLTexture] = [:]
    private var labels: [String: HearthLabelArt] = [:]
    private var lastTick: Double?
    private var quietSince = 0.0
    private var paceHint = MidgarStagePace.full
    private var backdrop: MTLTexture?
    private var drewFirstFrame = false
    private let onFirstFrame: (@Sendable () -> Void)?

    /// Seconds the stage stays at full rate after the field last moved, so settling bodies do not flick it between rates.
    private static let fullAfterMotion = 0.6
    /// How long the hearth keeps 60 frames a second after its last quick movement before it settles to 30.
    private static let calmAfterMotion = 6.0

    init(parts: HearthRenderer.Parts, size: SIMD2<Double>, onFirstFrame: (@Sendable () -> Void)? = nil) {
        self.parts = parts
        field = HearthField(size: size)
        self.onFirstFrame = onFirstFrame
    }

    @discardableResult
    func show(_ members: [HearthMember]) -> [String] {
        lock.withLock {
            let ignited = field.show(members)
            if look.reducedMotion { field.settle() }
            return ignited
        }
    }

    func resize(to size: SIMD2<Double>) {
        lock.withLock {
            field.resize(to: size)
            if look.reducedMotion { field.settle() }
        }
    }

    func setLook(_ next: HearthLook) {
        lock.withLock {
            guard next != look else { return }
            let motionChanged = next.reducedMotion != look.reducedMotion
            look = next
            field.drifts = !next.reducedMotion
            field.sparksRise = !next.reducedMotion
            field.sparkBudget = next.lowPower ? 70 : 150
            if motionChanged, next.reducedMotion { field.settle() }
        }
    }

    func setPicture(_ texture: MTLTexture, for id: String) {
        lock.withLock { pictures[id] = texture }
    }

    func setLabel(_ art: HearthLabelArt?, for id: String) {
        lock.withLock { labels[id] = art }
    }

    func forget(keeping ids: Set<String>) {
        lock.withLock {
            pictures = pictures.filter { ids.contains($0.key) }
            labels = labels.filter { ids.contains($0.key) }
        }
    }

    func ignite(_ id: String) {
        lock.withLock { field.ignite(id) }
    }

    func touch(at point: SIMD2<Double>?, velocity: SIMD2<Double>) {
        lock.withLock { field.touch(at: point, velocity: velocity) }
    }

    func press(_ id: String?) {
        lock.withLock { field.press(id) }
    }

    func body(at point: SIMD2<Double>) -> HearthBody? {
        lock.withLock { field.body(at: point) }
    }

    var bodies: [HearthBody] {
        lock.withLock { field.bodies }
    }

    /// Each favorite's radius at its place, which is what its label is sized for.
    var placeRadii: [String: Double] {
        lock.withLock { field.arrangement.places.mapValues(\.radius) }
    }

    var hasRoomForEveryone: Bool {
        lock.withLock { field.overflow == 0 }
    }

    func pace(at time: Double) -> MidgarStagePace {
        let (pace, lowPower) = lock.withLock { (paceHint, look.lowPower) }
        guard lowPower else { return pace }
        return pace == .full ? .calm : .rest
    }

    func isAtRest(at time: Double) -> Bool {
        lock.withLock { paceHint == .rest }
    }

    func phase(at time: Double) -> String {
        switch lock.withLock({ paceHint }) {
        case .full: "stirring"
        case .calm: "burning"
        case .rest: "resting"
        }
    }

    func draw(_ tick: MidgarStageTick, to drawable: CAMetalDrawable) {
        let width = drawable.texture.width
        let height = drawable.texture.height
        guard width > 1, height > 1, let buffer = parts.queue.makeCommandBuffer() else { return }
        let frame = advance(to: tick.time)
        var uniforms = frame.uniforms(width: width, height: height)
        guard let backdrop = backdropTexture(width: width, height: height) else { return }
        encodeBackdrop(into: backdrop, uniforms: &uniforms, buffer: buffer)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            buffer.commit()
            return
        }
        encoder.setRenderPipelineState(parts.composite)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentTexture(backdrop, index: 0)
        encoder.setFragmentSamplerState(parts.sampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encodeOrbs(frame, uniforms: &uniforms, encoder: encoder)
        encodeSparks(frame, uniforms: &uniforms, encoder: encoder)
        encodeLabels(frame, uniforms: &uniforms, encoder: encoder)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        if !drewFirstFrame {
            drewFirstFrame = true
            onFirstFrame?()
        }
    }

    /// One frame's copy of the field and the look, taken under the lock so the encoding that follows runs without it.
    private struct Frame {
        var bodies: [HearthBody]
        var sparks: [HearthSpark]
        var pictures: [String: MTLTexture]
        var labels: [String: HearthLabelArt]
        var look: HearthLook
        var time: Double
        var floor: Double
        var bedTop: Double
        var blaze: Double
        var fieldHeight: Double

        /// How long the room takes to fade in the first time the hearth draws.
        static let dawnLength = 0.35

        func point(_ value: SIMD2<Double>) -> SIMD2<Float> {
            SIMD2(Float(value.x * look.scale), Float((value.y + look.rise) * look.scale))
        }

        func uniforms(width: Int, height: Int) -> HearthFrameUniforms {
            var uniforms = HearthFrameUniforms()
            let scale = Float(look.scale)
            let shaderTime = Float(look.reducedMotion ? 14 : time.truncatingRemainder(dividingBy: 3600))
            uniforms.viewport = SIMD4(Float(width), Float(height), scale, shaderTime)
            let floorPixels = Float((floor + look.rise) * look.scale)
            let bedPixels = Float((bedTop + look.rise) * look.scale)
            let fade = max(Float(height) - floorPixels, 1)
            uniforms.field = SIMD4(fade, floorPixels, bedPixels, Float(blaze))
            let dawn = look.reducedMotion ? 1 : Float(min(time / Self.dawnLength, 1))
            uniforms.look = SIMD4(look.isLight ? 1 : 0, look.lowPower ? 1 : 0, dawn, 0)
            uniforms.accent = SIMD4(look.accent, 1)
            let lit = bodies
                .filter { $0.glow > 0.02 && $0.isShown }
                .sorted { $0.heat * $0.glow > $1.heat * $1.glow }
                .prefix(8)
            for (index, body) in lit.enumerated() {
                let flash = body.ignitionAge < 2 ? exp(-body.ignitionAge * 2) * 0.8 : 0
                let strength = Float((0.35 + 0.65 * body.heat) * body.glow * body.presence + flash)
                let center = point(body.position)
                uniforms.setLight(index, SIMD4(center.x, center.y, Float(body.radius * 2.6 * look.scale), strength))
            }
            return uniforms
        }
    }

    private func advance(to time: Double) -> Frame {
        lock.lock()
        defer { lock.unlock() }
        let step = lastTick.map { time - $0 } ?? 0
        lastTick = time
        if !look.reducedMotion { field.advance(by: step) }
        let busy = field.isBusy
        if busy { quietSince = field.time }
        if look.reducedMotion {
            paceHint = busy ? .calm : .rest
        } else {
            let still = field.time - quietSince
            paceHint = still < Self.fullAfterMotion ? .full : still < Self.calmAfterMotion ? .calm : .rest
        }
        return Frame(
            bodies: field.bodies,
            sparks: field.sparks,
            pictures: pictures,
            labels: labels,
            look: look,
            time: field.time,
            floor: field.floor,
            bedTop: field.bedTop,
            blaze: field.blaze,
            fieldHeight: field.size.y
        )
    }

    private func backdropTexture(width: Int, height: Int) -> MTLTexture? {
        let share = HearthRenderer.backdropShare
        let lowWidth = max((width + share - 1) / share, 1)
        let lowHeight = max((height + share - 1) / share, 1)
        if let backdrop, backdrop.width == lowWidth, backdrop.height == lowHeight { return backdrop }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: HearthRenderer.backdropFormat, width: lowWidth, height: lowHeight, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        backdrop = parts.device.makeTexture(descriptor: descriptor)
        return backdrop
    }

    private func encodeBackdrop(into texture: MTLTexture, uniforms: inout HearthFrameUniforms, buffer: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(parts.backdrop)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Coals first, then the live channels from the coolest up, so the hottest flame is in front.
    private func encodeOrbs(_ frame: Frame, uniforms: inout HearthFrameUniforms, encoder: MTLRenderCommandEncoder) {
        let order = frame.bodies
            .filter(\.isShown)
            .sorted { lhs, rhs in
                if (lhs.glow > 0.5) != (rhs.glow > 0.5) { return rhs.glow > 0.5 }
                return lhs.heat + lhs.press < rhs.heat + rhs.press
            }
        guard !order.isEmpty else { return }
        encoder.setRenderPipelineState(parts.orb)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentSamplerState(parts.sampler, index: 0)
        for body in order {
            var orb = HearthOrbUniforms()
            let swell = 0.55 + 0.45 * body.presence
            let radius = body.radius * swell * (1 + 0.07 * body.press) * frame.look.scale
            let reach = body.ignitionAge < 2.4 ? 5.9 : (body.glow > 0.01 ? 2.45 : 1.4)
            let center = frame.point(body.position)
            orb.frame = SIMD4(center.x, center.y, Float(radius), Float(radius * reach))
            orb.state = SIMD4(Float(body.heat), Float(body.glow), Float(body.presence), Float(body.press))
            orb.motion = SIMD4(Float(min(body.ignitionAge, 99)), Float(body.seed), 0, 0)
            encoder.setVertexBytes(&orb, length: MemoryLayout<HearthOrbUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&orb, length: MemoryLayout<HearthOrbUniforms>.stride, index: 1)
            encoder.setFragmentTexture(frame.pictures[body.id] ?? parts.blank, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    /// Up to 256 sparks go in one draw; each is its position, size and, packed into one number, its heat and age.
    private func encodeSparks(_ frame: Frame, uniforms: inout HearthFrameUniforms, encoder: MTLRenderCommandEncoder) {
        guard !frame.sparks.isEmpty else { return }
        let scale = Float(frame.look.scale)
        var packed = frame.sparks.prefix(250).map { spark -> SIMD4<Float> in
            let center = frame.point(spark.position)
            let heat = Float((min(max(spark.heat, 0), 0.99) * 100).rounded(.down))
            return SIMD4(center.x, center.y, Float(spark.size) * scale * 0.5, heat + Float(min(spark.fraction, 0.999)))
        }
        encoder.setRenderPipelineState(parts.spark)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setVertexBytes(&packed, length: MemoryLayout<SIMD4<Float>>.stride * packed.count, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: packed.count)
    }

    /// A live channel's name under its disc, and a coal's while a finger rests on it.
    private func encodeLabels(_ frame: Frame, uniforms: inout HearthFrameUniforms, encoder: MTLRenderCommandEncoder) {
        let shown = frame.bodies.compactMap { body -> (HearthBody, HearthLabelArt, Double)? in
            let alpha = body.presence * max(body.glow, body.press)
            guard alpha > 0.01, let art = frame.labels[body.id] else { return nil }
            return (body, art, alpha)
        }
        guard !shown.isEmpty else { return }
        encoder.setRenderPipelineState(parts.label)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentSamplerState(parts.sampler, index: 0)
        let scale = frame.look.scale
        for (body, art, alpha) in shown {
            let radius = body.radius * (0.55 + 0.45 * body.presence) * (1 + 0.07 * body.press)
            let top = body.position.y + radius + 2
            var label = HearthLabelUniforms()
            let origin = frame.point(SIMD2(body.position.x - art.size.x / 2, top))
            label.frame = SIMD4(origin.x.rounded(), origin.y.rounded(), Float(art.size.x * scale), Float(art.size.y * scale))
            label.tint = SIMD4(1, 1, 1, Float(alpha))
            encoder.setVertexBytes(&label, length: MemoryLayout<HearthLabelUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&label, length: MemoryLayout<HearthLabelUniforms>.stride, index: 1)
            encoder.setFragmentTexture(art.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }
}
