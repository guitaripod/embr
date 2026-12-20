import CoreGraphics
import Foundation
import EmbrCore
import Metal

extension ChatBeamRenderer {
    /// A beam drawn by its own shader into a small picture, on a dark page, at the frame a still beam shows with a
    /// little lift, so a preset's card looks like the beam it puts on. Nil until the pipeline is built, since building
    /// it here would hold the main thread.
    static func picture(of beam: ChatBeam, colors: [SIMD3<Float>], size: CGSize, scale: CGFloat) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice(),
              let parts = Parts.ready(device: device, pixelFormat: pixelFormat) else { return nil }
        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard width > 0, height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor),
              let buffer = parts.queue.makeCommandBuffer() else { return nil }
        var uniforms = ChatBeamUniforms()
        uniforms.viewport = SIMD4(Float(width), Float(height), Float(scale), 1)
        uniforms.timing = SIMD4(Float(ChatBeamScene.stillPhase), 0.25, -1, beam.form.shaderIndex)
        uniforms.look = SIMD4(Float(beam.brightness), Float(ChatMetrics.beamHeight * beam.height), 1, 1)
        let filled = colors + Array(repeating: SIMD3<Float>(1, 1, 1), count: max(0, 3 - colors.count))
        uniforms.color0 = SIMD4(filled[0], 1)
        uniforms.color1 = SIMD4(filled[1], 1)
        uniforms.color2 = SIMD4(filled[2], 1)
        var sparks = Array(repeating: SIMD4<Float>(0, 0, 0, 0), count: sparkSlots)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(parts.pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ChatBeamUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&sparks, length: MemoryLayout<SIMD4<Float>>.stride * sparks.count, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }
        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        texture.getBytes(&bytes, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
            space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
