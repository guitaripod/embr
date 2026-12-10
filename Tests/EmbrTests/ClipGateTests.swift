import Metal
import Testing

@testable import Embr

struct ClipGateTests {
    @Test func uniformsMatchTheShaderLayout() {
        #expect(MemoryLayout<ClipGateUniforms>.size == 48)
        #expect(MemoryLayout<ClipGateUniforms>.stride == 48)
    }

    @Test func theGatePipelineBuildsFromTheAppsMetallib() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let parts = try ClipGateRenderer.Parts.shared(device: device, pixelFormat: ClipGateRenderer.pixelFormat)
        #expect(parts.pipeline.label == "Clips gate")
    }
}
