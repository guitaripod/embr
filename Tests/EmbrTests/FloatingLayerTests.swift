import AVFoundation
import AVKit
import Combine
import EmbrCore
import Testing
import UIKit

@testable import Embr

/// The layer picture in picture floats. AVKit crashes the app when it makes a second controller for one that has had a
/// controller before, as it did when the chat's keyboard went down.
@MainActor
struct FloatingLayerTests {
    @Test func everyControllerGetsALayerOfItsOwn() throws {
        let player = AVPlayer(), picture = FloatingPicture(player: player, arrangement: .below, images: AppContainer.shared.images)
        picture.stage.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        var layers: [AVSampleBufferDisplayLayer] = []
        for _ in 0..<3 {
            let layer = try #require(picture.makeSource().sampleBufferDisplayLayer)
            #expect(!layers.contains { $0 === layer })
            #expect(picture.stage.displayLayer === layer)
            #expect(picture.stage.layer.sublayers?.count == 1)
            #expect(layer.superlayer === picture.stage.layer)
            #expect(layer.controlTimebase != nil)
            layers.append(layer)
        }
        picture.stage.frame.size = CGSize(width: 640, height: 360)
        picture.stage.layoutIfNeeded()
        #expect(picture.stage.displayLayer.frame == picture.stage.bounds)
    }

    /// While the window grows the layer's shape is the window's, and afterwards the picture's own is, on a layer that
    /// follows its page again.
    @Test func theLayerHasTheWindowsShapeOnlyWhileThatGrows() {
        let stage = FloatingPicture.Stage(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        stage.renew()
        stage.grow(to: 1)
        #expect(stage.displayLayer.videoGravity == .resizeAspectFill)
        #expect(stage.displayLayer.frame == CGRect(x: 70, y: 0, width: 180, height: 180))
        stage.restOnPicture()
        #expect(stage.displayLayer.videoGravity == .resizeAspect)
        stage.frame.size = CGSize(width: 640, height: 360)
        stage.layoutIfNeeded()
        #expect(stage.displayLayer.frame == stage.bounds)
    }

    @Test(.enabled(if: AVPictureInPictureController.isPictureInPictureSupported()))
    func theKeyboardComesAndGoesOverAChatThatFloats() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene), page = UIViewController(), player = HLSVideoPlayer(), chat = QuietChat()
        window.rootViewController = page
        window.isHidden = false
        defer { window.isHidden = true }
        page.view.addSubview(player.view)
        player.view.frame = CGRect(x: 0, y: 100, width: 320, height: 180)
        let buttons = FloatingPicture.Buttons(play: {}, pause: {}, skip: { _ in })
        player.float(with: chat, .below, buttons: buttons) { stage in
            stage.frame = player.view.frame
            page.view.insertSubview(stage, belowSubview: player.view)
        }
        for round in 0..<150 {
            player.setPictureInPictureSuspended(true)
            try await Task.sleep(for: .milliseconds(round % 3 * 15))
            player.setPictureInPictureSuspended(false)
            #expect(player.drawsWindow)
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

@MainActor
private final class QuietChat: FloatingChatSource {
    var floatingChanges: AnyPublisher<Void, Never> { Empty(completeImmediately: false).eraseToAnyPublisher() }
    var floatingLook: FloatingChatLook { FloatingChatLook(traits: UITraitCollection(userInterfaceStyle: .dark), catalog: EmoteCatalog(), badges: BadgeCatalog(), login: nil) }

    func floatingMessages(_ count: Int) async -> [ChatMessage] { [] }
}
