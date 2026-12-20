import Metal
import MidgarCore
import QuartzCore

/// Mirrors `ChatBeamUniforms` in `ChatBeamShader.metal` byte for byte.
nonisolated struct ChatBeamUniforms: Sendable {
    var viewport = SIMD4<Float>()
    var timing = SIMD4<Float>()
    var look = SIMD4<Float>()
    var color0 = SIMD4<Float>()
    var color1 = SIMD4<Float>()
    var color2 = SIMD4<Float>()
}

/// The pipeline and command queue every chat beam draws with, built once from the shader compiled into the app
/// (`ChatBeamShader.metal`), off the main thread at launch, so a channel page opens its beam without a compile.
enum ChatBeamRenderer {
    enum Failure: Error {
        case shaders
        case functions
        case pipeline
        case queue
    }

    static let pixelFormat: MTLPixelFormat = .bgra8Unorm
    static let sparkSlots = 8

    /// Unchecked because Metal's pipeline state and command queue are thread-safe and never change after init, so the
    /// stage's thread and the main thread can share them.
    final class Parts: @unchecked Sendable {
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState

        private static let lock = NSLock()
        /// Unsafe only to the compiler: every read and write of it holds `lock`.
        nonisolated(unsafe) private static var made: [String: Parts] = [:]

        static func shared(device: MTLDevice, pixelFormat: MTLPixelFormat) throws -> Parts {
            let key = key(device: device, pixelFormat: pixelFormat)
            return try lock.withLock {
                if let parts = made[key] { return parts }
                let parts = try Parts(device: device, pixelFormat: pixelFormat)
                made[key] = parts
                return parts
            }
        }

        /// The parts if they are already built, never building them: for work on the main thread, which a compile would
        /// hold.
        static func ready(device: MTLDevice, pixelFormat: MTLPixelFormat) -> Parts? {
            let key = key(device: device, pixelFormat: pixelFormat)
            return lock.withLock { made[key] }
        }

        private static func key(device: MTLDevice, pixelFormat: MTLPixelFormat) -> String {
            "\(device.registryID)-\(pixelFormat.rawValue)"
        }

        private init(device: MTLDevice, pixelFormat: MTLPixelFormat) throws {
            guard let library = try? device.makeDefaultLibrary(bundle: .main) else { throw Failure.shaders }
            guard let vertex = library.makeFunction(name: "chat_beam_vertex"),
                  let fragment = library.makeFunction(name: "chat_beam_fragment") else {
                throw Failure.functions
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "Chat beam"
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

    /// The pipeline, built off the main thread if it is not yet: compiling it holds an iPhone XS for about 600 ms.
    static func parts() async -> Parts? {
        await Task.detached(priority: .userInitiated) {
            guard let device = MTLCreateSystemDefaultDevice() else { return nil }
            return try? Parts.shared(device: device, pixelFormat: pixelFormat)
        }.value
    }

    static func prepare(after delay: Duration = .seconds(1.5)) {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: delay)
            guard let device = MTLCreateSystemDefaultDevice() else { return }
            let began = CACurrentMediaTime()
            do {
                _ = try Parts.shared(device: device, pixelFormat: pixelFormat)
                MidgarLog.info("Chat beam pipeline ready in \(Int((CACurrentMediaTime() - began) * 1000)) ms", category: .ui)
            } catch {
                MidgarLog.error("Chat beam pipeline failed: \(error)", category: .ui)
            }
        }
    }
}
