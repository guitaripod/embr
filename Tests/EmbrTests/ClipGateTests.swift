import Metal
import Testing
import UIKit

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

    @Test(arguments: [
        (CGSize(width: 375, height: 812), CGRect(x: 0, y: 405, width: 375, height: 2)),
        (CGSize(width: 812, height: 375), CGRect(x: 405, y: 0, width: 2, height: 375)),
        (CGSize(width: 1032, height: 1376), CGRect(x: 515, y: 0, width: 2, height: 1376)),
    ])
    @MainActor func theCoversSeamStaysOnOneLineOfTheGlassAsAPhoneTurns(window: CGSize, seam: CGRect) {
        let cover = ClipGateCover(accent: SIMD3(0.6, 0.4, 1))
        cover.frame = CGRect(origin: .zero, size: window)
        cover.layoutIfNeeded()
        #expect(cover.subviews.last?.frame == seam)
    }
}
