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
    /// Points of the stage left of the field, under bars that stand at the page's side.
    var left: Double = 0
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
    private var lifted: String?
    private var lastTick: Double?
    private var paceHint = MidgarStagePace.full
    private var backdrop: MTLTexture?
    private var backdropTime: Double?
    private var lookChanged = true
    /// The room behind the favorites moves slowly, so at 120 frames a second it is drawn on every other frame.
    private static let backdropInterval = 0.012
    private var drewFirstFrame = false
    private let cost = HearthCost()
    private let backdropPass = MTLRenderPassDescriptor()
    private let screenPass = MTLRenderPassDescriptor()
    private var packedSparks: [SIMD4<Float>] = []
    private var costedPace: MidgarStagePace?
    private let onFirstFrame: (@Sendable () -> Void)?


    init(parts: HearthRenderer.Parts, size: SIMD2<Double>, onFirstFrame: (@Sendable () -> Void)? = nil) {
        self.parts = parts
        field = HearthField(size: size)
        self.onFirstFrame = onFirstFrame
        backdropPass.colorAttachments[0].loadAction = .dontCare
        backdropPass.colorAttachments[0].storeAction = .store
        screenPass.colorAttachments[0].loadAction = .dontCare
        screenPass.colorAttachments[0].storeAction = .store
        packedSparks.reserveCapacity(Self.mostSparks)
    }

    #if DEBUG
    /// `SHOT_HEARTHBENCH=<n>` draws every frame `n` more times into a texture off screen and logs the GPU's time for
    /// one of them, which keeps the GPU at its full clock: a frame's real cost, where the time a lone frame takes
    /// mostly says how far the GPU slowed its clock down.
    private static let benchRepeats = max(Int(ProcessInfo.processInfo.environment["SHOT_HEARTHBENCH"] ?? "0") ?? 0, 0)
    #else
    private static let benchRepeats = 0
    #endif

    /// Sparks drawn in one frame at most; the field keeps fewer.
    private static let mostSparks = 250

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
            lookChanged = true
            field.headroom = next.rise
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

    /// Leaves out the favorite a menu or a drag has lifted out of the fire, so only its lifted picture shows.
    func lift(_ id: String?) {
        lock.withLock { lifted = id }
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

    @discardableResult
    func grab(_ id: String, at point: SIMD2<Double>) -> Bool {
        lock.withLock { field.grab(id, at: point) }
    }

    func drag(to point: SIMD2<Double>, velocity: SIMD2<Double>) {
        lock.withLock { field.drag(to: point, velocity: velocity) }
    }

    func release(throwing velocity: SIMD2<Double>) {
        lock.withLock { field.release(throwing: velocity) }
    }

    func poke(_ id: String) {
        lock.withLock {
            field.poke(id)
            if look.reducedMotion { field.settle() }
        }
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
        Self.name(of: lock.withLock { paceHint })
    }

    private static func name(of pace: MidgarStagePace) -> String {
        switch pace {
        case .full: "stirring"
        case .calm: "burning"
        case .rest: "resting"
        }
    }

    private func reportCostIfThePaceChanged(to pace: MidgarStagePace) {
        defer { costedPace = pace }
        guard let costedPace, costedPace != pace else { return }
        cost.report(Self.name(of: costedPace))
    }

    func draw(_ tick: MidgarStageTick, to drawable: CAMetalDrawable) {
        let width = drawable.texture.width
        let height = drawable.texture.height
        guard width > 1, height > 1, let buffer = parts.queue.makeCommandBuffer() else { return }
        let began = CACurrentMediaTime()
        let frame = advance(to: tick.time)
        reportCostIfThePaceChanged(to: frame.pace)
        var uniforms = frame.uniforms(width: width, height: height)
        guard let backdrop = backdropTexture(width: width, height: height) else { return }
        let redrawsBackdrop = frame.lookChanged || backdropTime.map { tick.time - $0 >= Self.backdropInterval || tick.time < $0 } ?? true
        if redrawsBackdrop { backdropTime = tick.time }
        guard encodeFrame(frame, uniforms: &uniforms, backdrop: backdrop, redrawsBackdrop: redrawsBackdrop, target: drawable.texture, buffer: buffer) else {
            buffer.commit()
            return
        }
        buffer.present(drawable)
        let cost = cost
        if Self.benchRepeats == 0 {
            buffer.addCompletedHandler { done in cost.addGPU(done.gpuEndTime - done.gpuStartTime) }
        }
        buffer.commit()
        bench(frame, uniforms: &uniforms, backdrop: backdrop, like: drawable.texture)
        if self.cost.addCPU(CACurrentMediaTime() - began) >= HearthCost.longestStretch {
            self.cost.report(Self.name(of: frame.pace))
        }
        if !drewFirstFrame {
            drewFirstFrame = true
            onFirstFrame?()
        }
    }

    private var benchTarget: MTLTexture?

    /// Draws the frame again off screen for `SHOT_HEARTHBENCH` and logs its GPU time instead of the screen frame's.
    private func bench(_ frame: Frame, uniforms: inout HearthFrameUniforms, backdrop: MTLTexture, like drawable: MTLTexture) {
        let repeats = Self.benchRepeats
        guard repeats > 0, let bench = parts.queue.makeCommandBuffer() else { return }
        if benchTarget?.width != drawable.width || benchTarget?.height != drawable.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: drawable.pixelFormat, width: drawable.width, height: drawable.height, mipmapped: false)
            descriptor.usage = [.renderTarget]
            descriptor.storageMode = .private
            benchTarget = parts.device.makeTexture(descriptor: descriptor)
        }
        guard let benchTarget else { return }
        for _ in 0..<repeats {
            _ = encodeFrame(frame, uniforms: &uniforms, backdrop: backdrop, redrawsBackdrop: true, target: benchTarget, buffer: bench)
        }
        let cost = cost
        bench.addCompletedHandler { done in cost.addGPU((done.gpuEndTime - done.gpuStartTime) / Double(repeats)) }
        bench.commit()
    }

    private func encodeFrame(
        _ frame: Frame,
        uniforms: inout HearthFrameUniforms,
        backdrop: MTLTexture,
        redrawsBackdrop: Bool,
        target: MTLTexture,
        buffer: MTLCommandBuffer
    ) -> Bool {
        if redrawsBackdrop { encodeBackdrop(into: backdrop, uniforms: &uniforms, buffer: buffer) }
        screenPass.colorAttachments[0].texture = target
        defer { screenPass.colorAttachments[0].texture = nil }
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: screenPass) else { return false }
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
        return true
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
        var pace: MidgarStagePace
        var lookChanged: Bool

        /// How long the room takes to fade in the first time the hearth draws.
        static let dawnLength = 0.35

        func point(_ value: SIMD2<Double>) -> SIMD2<Float> {
            SIMD2(Float((value.x + look.left) * look.scale), Float((value.y + look.rise) * look.scale))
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
            uniforms.haloTone = SIMD4(HearthTone.ramp(0.5, accent: look.accent, isLight: look.isLight), 1)
            uniforms.waveTone = SIMD4(HearthTone.ramp(0.75, accent: look.accent, isLight: look.isLight), 1)
            let lit = bodies
                .filter { $0.glow > 0.02 && $0.isShown }
                .sorted { $0.heat * $0.glow > $1.heat * $1.glow }
                .prefix(8)
            for (index, body) in lit.enumerated() {
                let flash = body.ignitionAge < 2 ? exp(-body.ignitionAge * 2) * 0.8 : 0
                let strength = Float((0.35 + 0.65 * body.heat) * body.glow * body.presence + flash)
                let center = point(body.position)
                let tone = HearthTone.ramp(min(max(0.55 + strength * 0.45, 0), 1) * 0.8, accent: look.accent, isLight: look.isLight)
                uniforms.setLight(index, SIMD4(center.x, center.y, Float(body.radius * 2.6 * look.scale), strength), tone: tone)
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
        if look.reducedMotion {
            paceHint = field.isBusy ? .calm : .rest
        } else {
            paceHint = .full
        }
        let changed = lookChanged
        lookChanged = false
        let lifted = lifted
        return Frame(
            bodies: lifted.map { id in field.bodies.filter { $0.id != id } } ?? field.bodies,
            sparks: field.sparks,
            pictures: pictures,
            labels: labels,
            look: look,
            time: field.time,
            floor: field.floor,
            bedTop: field.bedTop,
            blaze: field.blaze,
            fieldHeight: field.size.y,
            pace: paceHint,
            lookChanged: changed
        )
    }

    private func backdropTexture(width: Int, height: Int) -> MTLTexture? {
        let share = HearthRenderer.backdropShare
        let lowWidth = max((width + share - 1) / share, 1)
        let lowHeight = max((height + share - 1) / share, 1)
        if let backdrop, backdrop.width == lowWidth, backdrop.height == lowHeight { return backdrop }
        backdropTime = nil
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: HearthRenderer.backdropFormat, width: lowWidth, height: lowHeight, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        backdrop = parts.device.makeTexture(descriptor: descriptor)
        return backdrop
    }

    private func encodeBackdrop(into texture: MTLTexture, uniforms: inout HearthFrameUniforms, buffer: MTLCommandBuffer) {
        backdropPass.colorAttachments[0].texture = texture
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: backdropPass) else { return }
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
        var current: MTLRenderPipelineState?
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentSamplerState(parts.sampler, index: 0)
        for body in order {
            var orb = HearthOrbUniforms()
            let swell = 0.55 + 0.45 * body.presence
            let radius = body.radius * swell * (1 + 0.07 * body.press) * frame.look.scale
            let reach = Self.reach(of: body)
            let center = frame.point(body.position)
            orb.frame = SIMD4(center.x, center.y, Float(radius), Float(radius * reach))
            orb.state = SIMD4(Float(body.heat), Float(body.glow), Float(body.presence), Float(body.press))
            orb.motion = SIMD4(Float(min(body.ignitionAge, 99)), Float(body.seed), Float(cos(body.angle)), Float(sin(body.angle)))
            let pipeline = Self.isCoal(body) ? parts.coal : parts.orb
            if current !== pipeline {
                encoder.setRenderPipelineState(pipeline)
                current = pipeline
            }
            encoder.setVertexBytes(&orb, length: MemoryLayout<HearthOrbUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&orb, length: MemoryLayout<HearthOrbUniforms>.stride, index: 1)
            encoder.setFragmentTexture(frame.pictures[body.id] ?? parts.blank, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: Self.orbVertices)
        }
    }

    /// Three corners for each of the twelve slices of an orb's fan (`hearth_orb_vertex`).
    private static let orbVertices = 36

    /// A favorite with no glow left and no ignition still showing draws with the coal shader alone.
    private static func isCoal(_ body: HearthBody) -> Bool {
        body.glow < 0.001 && body.ignitionAge >= 3
    }

    /// How far out from its centre, in radii, anything of a favorite can be seen: a channel catching fire throws its
    /// ring of light far; a live one as far as its tallest tongue or its halo fading under one step of colour; a coal
    /// its embers' glow.
    private static func reach(of body: HearthBody) -> Double {
        guard body.ignitionAge >= 2.4 else { return 5.9 }
        guard body.glow > 0.01 else { return 1.4 }
        let heat = body.heat
        let corona = (0.18 + 0.45 * heat) * 1.3 * (1 + 0.2 * body.press) * 1.3
        let halo = log(max((0.10 + 0.22 * heat) * body.glow / 0.003, 1)) / 3.6
        return min(max(1.4, 1 + max(corona, halo) + 0.04), 2.45)
    }

    /// Up to 256 sparks go in one draw; each is its position, size and, packed into one number, its heat and age.
    private func encodeSparks(_ frame: Frame, uniforms: inout HearthFrameUniforms, encoder: MTLRenderCommandEncoder) {
        guard !frame.sparks.isEmpty else { return }
        let scale = Float(frame.look.scale)
        packedSparks.removeAll(keepingCapacity: true)
        for spark in frame.sparks.prefix(Self.mostSparks) {
            let center = frame.point(spark.position)
            let heat = Float((min(max(spark.heat, 0), 0.99) * 100).rounded(.down))
            packedSparks.append(SIMD4(center.x, center.y, Float(spark.size) * scale * 0.5, heat + Float(min(spark.fraction, 0.999))))
        }
        encoder.setRenderPipelineState(parts.spark)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HearthFrameUniforms>.stride, index: 0)
        packedSparks.withUnsafeBytes { bytes in
            encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 1)
        }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: packedSparks.count)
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
