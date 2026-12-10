import Metal
import MidgarCore
import QuartzCore

/// Mirrors `ClipGateUniforms` in `ClipGateShader.metal` byte for byte.
struct ClipGateUniforms: Sendable {
    var viewport = SIMD4<Float>()
    var timing = SIMD4<Float>()
    var look = SIMD4<Float>()
}

/// The one pipeline and command queue the clip gate draws with. The shader is compiled into the app
/// (`ClipGateShader.metal`); the pipeline state is built once, off the main thread at launch, and every later gate
/// opens on the same objects.
enum ClipGateRenderer {
    enum Failure: Error {
        case shaders
        case functions
        case pipeline
        case queue
    }

    static let pixelFormat: MTLPixelFormat = .bgra8Unorm

    final class Parts: @unchecked Sendable {
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState

        private static let lock = NSLock()
        nonisolated(unsafe) private static var made: [String: Parts] = [:]

        static func shared(device: MTLDevice, pixelFormat: MTLPixelFormat) throws -> Parts {
            let key = "\(device.registryID)-\(pixelFormat.rawValue)"
            return try lock.withLock {
                if let parts = made[key] { return parts }
                let parts = try Parts(device: device, pixelFormat: pixelFormat)
                made[key] = parts
                return parts
            }
        }

        private init(device: MTLDevice, pixelFormat: MTLPixelFormat) throws {
            guard let library = try? device.makeDefaultLibrary(bundle: .main) else { throw Failure.shaders }
            guard let vertex = library.makeFunction(name: "clip_gate_vertex"),
                  let fragment = library.makeFunction(name: "clip_gate_fragment") else {
                throw Failure.functions
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "Clips gate"
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = pixelFormat
            attachment.isBlendingEnabled = false
            do {
                pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                throw Failure.pipeline
            }
            guard let queue = device.makeCommandQueue() else { throw Failure.queue }
            self.queue = queue
        }
    }

    static func prepare(after delay: Duration = .seconds(1)) {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: delay)
            guard let device = MTLCreateSystemDefaultDevice() else { return }
            let began = CACurrentMediaTime()
            do {
                _ = try Parts.shared(device: device, pixelFormat: pixelFormat)
                let ms = Int((CACurrentMediaTime() - began) * 1000)
                MidgarLog.info("Clips gate pipelines ready in \(ms) ms", category: .ui)
            } catch {
                MidgarLog.error("Clips gate pipelines failed: \(error)", category: .ui)
            }
        }
    }
}
