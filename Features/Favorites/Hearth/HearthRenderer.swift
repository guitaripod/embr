import Metal
import MidgarCore
import QuartzCore

/// Mirrors `HearthFrame` in `HearthShader.metal` byte for byte.
struct HearthFrameUniforms: Sendable {
    var viewport = SIMD4<Float>()
    var field = SIMD4<Float>()
    var look = SIMD4<Float>()
    var accent = SIMD4<Float>()
    var lights: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)

    mutating func setLight(_ index: Int, _ value: SIMD4<Float>) {
        switch index {
        case 0: lights.0 = value
        case 1: lights.1 = value
        case 2: lights.2 = value
        case 3: lights.3 = value
        case 4: lights.4 = value
        case 5: lights.5 = value
        case 6: lights.6 = value
        case 7: lights.7 = value
        default: break
        }
    }
}

/// Mirrors `HearthOrb` in `HearthShader.metal`.
struct HearthOrbUniforms: Sendable {
    var frame = SIMD4<Float>()
    var state = SIMD4<Float>()
    var motion = SIMD4<Float>()
}

/// Mirrors `HearthLabel` in `HearthShader.metal`.
struct HearthLabelUniforms: Sendable {
    var frame = SIMD4<Float>()
    var tint = SIMD4<Float>()
}

/// The pipelines and command queue the Favorites hearth draws with. The shaders are compiled into the app
/// (`HearthShader.metal`); the pipeline states are built once, off the main thread a little after launch, so the first
/// visit to Favorites opens on finished objects.
enum HearthRenderer {
    enum Failure: Error {
        case shaders
        case functions(String)
        case pipeline(String)
        case queue
        case sampler
        case placeholder
    }

    static let pixelFormat: MTLPixelFormat = .bgra8Unorm
    static let backdropFormat: MTLPixelFormat = .rgba16Float
    /// The backdrop is soft everywhere, so it is drawn at a third of the pixels along each edge and stretched.
    static let backdropShare = 3

    final class Parts: @unchecked Sendable {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let backdrop: MTLRenderPipelineState
        let composite: MTLRenderPipelineState
        let orb: MTLRenderPipelineState
        let label: MTLRenderPipelineState
        let spark: MTLRenderPipelineState
        let sampler: MTLSamplerState
        let blank: MTLTexture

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
            self.device = device
            guard let library = try? device.makeDefaultLibrary(bundle: .main) else { throw Failure.shaders }
            backdrop = try Self.pipeline(device, library, "hearth_screen_vertex", "hearth_backdrop_fragment", format: HearthRenderer.backdropFormat, blends: false)
            composite = try Self.pipeline(device, library, "hearth_screen_vertex", "hearth_composite_fragment", format: pixelFormat, blends: false)
            orb = try Self.pipeline(device, library, "hearth_orb_vertex", "hearth_orb_fragment", format: pixelFormat, blends: true)
            label = try Self.pipeline(device, library, "hearth_label_vertex", "hearth_label_fragment", format: pixelFormat, blends: true)
            spark = try Self.pipeline(device, library, "hearth_spark_vertex", "hearth_spark_fragment", format: pixelFormat, blends: true)
            guard let queue = device.makeCommandQueue() else { throw Failure.queue }
            self.queue = queue
            let samplerDescriptor = MTLSamplerDescriptor()
            samplerDescriptor.minFilter = .linear
            samplerDescriptor.magFilter = .linear
            samplerDescriptor.mipFilter = .linear
            samplerDescriptor.sAddressMode = .clampToEdge
            samplerDescriptor.tAddressMode = .clampToEdge
            guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else { throw Failure.sampler }
            self.sampler = sampler
            let blankDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
            guard let blank = device.makeTexture(descriptor: blankDescriptor) else { throw Failure.placeholder }
            var pixel: UInt32 = 0xFF1A_1420
            blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
            self.blank = blank
        }

        /// Every pass draws premultiplied colour, so light that adds to what is under it carries no alpha.
        private static func pipeline(
            _ device: MTLDevice,
            _ library: MTLLibrary,
            _ vertex: String,
            _ fragment: String,
            format: MTLPixelFormat,
            blends: Bool
        ) throws -> MTLRenderPipelineState {
            guard let vertexFunction = library.makeFunction(name: vertex) else { throw Failure.functions(vertex) }
            guard let fragmentFunction = library.makeFunction(name: fragment) else { throw Failure.functions(fragment) }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "Hearth \(fragment)"
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragmentFunction
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = format
            attachment.isBlendingEnabled = blends
            if blends {
                attachment.rgbBlendOperation = .add
                attachment.alphaBlendOperation = .add
                attachment.sourceRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            do {
                return try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                throw Failure.pipeline("\(fragment): \(error)")
            }
        }
    }

    /// Whether this device has Metal at all.
    static let isSupported = MTLCreateSystemDefaultDevice() != nil

    /// The shared pipelines, compiled off the main thread when they are not ready yet, handed back on the main thread.
    static func parts(_ completion: @escaping @MainActor @Sendable (Parts?) -> Void) {
        Task.detached(priority: .userInitiated) {
            let parts = MTLCreateSystemDefaultDevice().flatMap { try? Parts.shared(device: $0, pixelFormat: pixelFormat) }
            await MainActor.run { completion(parts) }
        }
    }

    static func prepare(after delay: Duration = .milliseconds(2600)) {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: delay)
            guard let device = MTLCreateSystemDefaultDevice() else { return }
            let began = CACurrentMediaTime()
            do {
                _ = try Parts.shared(device: device, pixelFormat: pixelFormat)
                MidgarLog.info("Hearth pipelines ready in \(Int((CACurrentMediaTime() - began) * 1000)) ms", category: .ui)
            } catch {
                MidgarLog.error("Hearth pipelines failed: \(error)", category: .ui)
            }
        }
    }
}
