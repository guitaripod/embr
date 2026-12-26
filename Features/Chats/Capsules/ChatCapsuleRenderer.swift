import Metal
import MidgarCore
import QuartzCore

/// Mirrors `CapsuleStage` in `ChatCapsuleShader.metal`: the drawable's size, the screen's scale and the clock.
nonisolated struct ChatCapsuleStageUniforms: Sendable {
    var viewport = SIMD4<Float>()
}

/// Mirrors `Capsule` in `ChatCapsuleShader.metal` byte for byte. The first color's `w` is how far the effect has come
/// in, the second's whether the letters on a capsule in front are white.
nonisolated struct ChatCapsuleInstance: Sendable {
    var rect = SIMD4<Float>()
    var state = SIMD4<Float>()
    var look = SIMD4<Float>()
    var base = SIMD4<Float>()
    var edge = SIMD4<Float>()
    var color0 = SIMD4<Float>()
    var color1 = SIMD4<Float>()
    var color2 = SIMD4<Float>()
}

/// The pipeline and command queue the chats' capsules are drawn with, built once from the shader compiled into the app
/// (`ChatCapsuleShader.metal`) and off the main thread at launch, so the Chats tab opens without a compile.
enum ChatCapsuleRenderer {
    enum Failure: Error {
        case shaders
        case functions
        case queue
    }

    static let pixelFormat: MTLPixelFormat = .bgra8Unorm

    /// Unchecked because Metal's pipeline state and command queue are thread-safe and never change after init, so the
    /// stage's thread and the main thread can share them.
    final class Parts: @unchecked Sendable {
        let queue: MTLCommandQueue
        let pipeline: MTLRenderPipelineState

        private static let lock = NSLock()
        /// Unsafe only to the compiler: every read and write of it holds `lock`.
        nonisolated(unsafe) private static var made: Parts?

        static func shared(device: MTLDevice) throws -> Parts {
            try lock.withLock {
                if let made { return made }
                let parts = try Parts(device: device)
                made = parts
                return parts
            }
        }

        private init(device: MTLDevice) throws {
            guard let library = try? device.makeDefaultLibrary(bundle: .main) else { throw Failure.shaders }
            guard let vertex = library.makeFunction(name: "chat_capsule_vertex"),
                  let fragment = library.makeFunction(name: "chat_capsule_fragment") else { throw Failure.functions }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "Chat capsules"
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = ChatCapsuleRenderer.pixelFormat
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            guard let queue = device.makeCommandQueue() else { throw Failure.queue }
            self.queue = queue
        }
    }

    /// The pipeline, built off the main thread if it is not yet.
    static func parts() async -> Parts? {
        await Task.detached(priority: .userInitiated) {
            guard let device = MTLCreateSystemDefaultDevice() else { return nil }
            return try? Parts.shared(device: device)
        }.value
    }

    static func prepare(after delay: Duration = .seconds(2)) {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: delay)
            guard let device = MTLCreateSystemDefaultDevice() else { return }
            let began = CACurrentMediaTime()
            do {
                _ = try Parts.shared(device: device)
                MidgarLog.info("Chat capsule pipeline ready in \(Int((CACurrentMediaTime() - began) * 1000)) ms", category: .ui)
            } catch {
                MidgarLog.error("Chat capsule pipeline failed: \(error)", category: .ui)
            }
        }
    }
}
