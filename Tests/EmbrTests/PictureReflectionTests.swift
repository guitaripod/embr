import QuartzCore
import Testing
@testable import Embr

@MainActor
struct PictureReflectionTests {
    /// The top edge stays where it is and the bottom one goes a picture's height above it.
    @Test func turnsOverTheTopEdge() {
        let turn = CATransform3DGetAffineTransform(PictureMirrorView.reflection(height: 200))
        #expect(CGPoint(x: 30, y: -100).applying(turn) == CGPoint(x: 30, y: -100))
        #expect(CGPoint(x: 30, y: 100).applying(turn) == CGPoint(x: 30, y: -300))
    }

    @Test func aFloatingPlayerReflectsNothing() {
        let video = VideoViewController(source: .live(login: "lumenfox"), active: false)
        video.loadViewIfNeeded()
        video.setReflecting(true)
        #expect(video.mirror.isReflecting)
        video.setMiniPlayerMode(true)
        #expect(!video.mirror.isReflecting)
    }
}
