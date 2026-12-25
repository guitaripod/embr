import EmbrCore
import Testing
import UIKit
@testable import Embr

@MainActor
struct PictureReflectionTests {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))

    private func painting(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 320, height: 180)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        }
    }

    /// What the strip shows at its foot, blue, green, red.
    private func foot(of strip: PictureReflectionView) throws -> [Int] {
        let contents = try #require(strip.layer.contents)
        let image = contents as! CGImage
        let bytes = try #require(image.dataProvider?.data as Data?)
        let last = (image.height - 1) * image.bytesPerRow + image.width / 2 * 4
        return (0..<3).map { Int(bytes[last + $0]) }
    }

    private func wait(until isDone: () -> Bool) async throws {
        for _ in 0..<100 where !isDone() { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func showsThePictureUnderItAndFollowsIt() async throws {
        let strip = PictureReflectionView(frame: CGRect(x: 0, y: 0, width: 400, height: 60))
        var picture = painting(UIColor(red: 0.4, green: 0.1, blue: 0.1, alpha: 1))
        strip.picture = { .still(picture, CGRect(x: 0, y: 60, width: 400, height: 225)) }
        window.isHidden = false
        window.addSubview(strip)
        try await wait { strip.layer.contents != nil }
        let first = try foot(of: strip)
        #expect(first[2] > 80 && first[0] < 40)
        picture = painting(UIColor(red: 0.1, green: 0.1, blue: 0.4, alpha: 1))
        try await wait { (try? foot(of: strip)).map { $0[0] > 80 && $0[2] < 45 } ?? false }
        let next = try foot(of: strip)
        #expect(next[0] > 80 && next[2] < 45)
        window.isHidden = true
    }

    /// The display draws the video by itself, so the player stands on the page as it does anywhere else and nothing of the
    /// strip lies over it.
    @Test func leavesThePlayerAlone() throws {
        let page = ChannelViewController(channel: ChannelInfo(
            id: "1", broadcasterLogin: "lumenfox", broadcasterName: "Lumen Fox", gameID: "", gameName: "", title: "", language: "", tags: [], isLive: true
        ))
        page.loadViewIfNeeded()
        page.view.frame = window.bounds
        page.view.layoutIfNeeded()
        let video = try #require(page.videoController)
        #expect(video.player.view.superview === video.view)
        let strip = page.reflection.convert(page.reflection.bounds, to: page.view), player = video.view.convert(video.view.bounds, to: page.view)
        #expect(!strip.insetBy(dx: 0, dy: 0.5).intersects(player))
        #expect(page.reflection.layer.sublayers?.isEmpty != false)
    }
}
