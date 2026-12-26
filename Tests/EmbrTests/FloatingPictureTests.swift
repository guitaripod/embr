import Combine
import CoreVideo
import EmbrCore
import Foundation
import ImageIO
import SDWebImage
import Testing
import UIKit

@testable import Embr

/// The picture that floats with its chat.
struct FloatingPictureTests {
    private func frame(_ width: Int, _ height: Int, luma: UInt8 = 16) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &buffer)
        let made = try #require(buffer)
        CVPixelBufferLockBaseAddress(made, [])
        let planes = try #require(VideoPlanes(made))
        planes.clear()
        memset(planes.luma, Int32(luma), planes.lumaRowBytes * height)
        return made
    }

    private func filled(_ color: CGColor, _ width: Int, _ height: Int, isOpaque: Bool) throws -> PlanarPicture {
        try #require(PlanarPicture(width: width, height: height, isOpaque: isOpaque) { context in
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        })
    }

    private func near(_ value: UInt8, _ wanted: Int, by: Int = 2) -> Bool { abs(Int(value) - wanted) <= by }

    @Test func colorsAreThoseOfHighDefinitionVideo() throws {
        let colors: [(CGColor, y: Int, cb: Int, cr: Int)] = [
            (CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), 235, 128, 128),
            (CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), 16, 128, 128),
            (CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), 63, 102, 240),
            (CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), 32, 240, 118),
        ]
        for color in colors {
            let buffer = try frame(16, 16), planes = try #require(VideoPlanes(buffer))
            try filled(color.0, 16, 16, isOpaque: true).put(into: planes, x: 0, y: 0, rows: 0..<16, columns: 0..<16)
            #expect(near(planes.luma[0], color.y))
            #expect(near(planes.chroma[0], color.cb))
            #expect(near(planes.chroma[1], color.cr))
        }
    }

    @Test func whatIsHalfOpaqueLetsHalfOfTheFrameThrough() throws {
        let buffer = try frame(16, 16, luma: 235), planes = try #require(VideoPlanes(buffer))
        try filled(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.5), 8, 8, isOpaque: false).put(into: planes, x: 4, y: 4, rows: 0..<16, columns: 0..<16)
        #expect(near(planes.luma[6 * planes.lumaRowBytes + 6], 126))
        #expect(planes.luma[0] == 235)
        #expect(near(planes.chroma[3 * planes.chromaRowBytes + 6], 128, by: 1))
    }

    @Test func nothingIsDrawnBesideItsPlace() throws {
        let buffer = try frame(32, 32), planes = try #require(VideoPlanes(buffer))
        try filled(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), 32, 64, isOpaque: true).put(into: planes, x: -4, y: -20, rows: 8..<24, columns: 4..<20)
        for y in 0..<32 {
            for x in 0..<32 {
                let isInside = (8..<24).contains(y) && (4..<20).contains(x)
                #expect(near(planes.luma[y * planes.lumaRowBytes + x], isInside ? 235 : 16))
            }
        }
    }

    /// A picture that is white for a tenth of a second and black for the next.
    private func blinking() throws -> SDAnimatedImage {
        let data = NSMutableData()
        let file = try #require(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, 2, nil))
        for color in [UIColor.white, .black] {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
            let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary
            CGImageDestinationAddImage(file, try #require(image.cgImage), delay)
        }
        #expect(CGImageDestinationFinalize(file))
        return try #require(SDAnimatedImage(data: data as Data))
    }

    @Test func emotesMove() async throws {
        let reel = EmoteReel(try blinking(), width: 8, height: 8)
        func brightness(at time: Double) throws -> UInt8 {
            let buffer = try frame(8, 8), planes = try #require(VideoPlanes(buffer))
            reel.frame(at: time)?.put(into: planes, x: 0, y: 0, rows: 0..<8, columns: 0..<8)
            return planes.luma[4 * planes.lumaRowBytes + 4]
        }
        for _ in 0..<200 where try brightness(at: 0.15) != 16 || brightness(at: 0.05) != 235 { try await Task.sleep(for: .milliseconds(10)) }
        for turn in 0..<3 {
            #expect(near(try brightness(at: Double(turn) * 0.2 + 0.05), 235))
            #expect(near(try brightness(at: Double(turn) * 0.2 + 0.15), 16))
        }
    }

    @Test func newRowsMoveInWithoutEverGoingBack() {
        #expect(FloatingCompositor.scrolled(80, after: 0) == 0)
        #expect(FloatingCompositor.scrolled(80, after: FloatingCompositor.scrollTime) == 80)
        #expect(FloatingCompositor.scrolled(0, after: 0) == 0)
        let steps = (0...13).map { FloatingCompositor.scrolled(80, after: Double($0) / 60) }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(steps.allSatisfy { $0.isMultiple(of: 2) })
    }

    @MainActor @Test func aNewMessageMovesTheChatUpByItsOwnHeight() async throws {
        let source = StubChat(), painted = Painted()
        let painter = FloatingChatPainter(source: source, images: NoPictures()) { painted.strips.append($0) }
        defer { painter.stop() }
        source.messages = (0..<12).map { StubChat.message($0, "message number \($0)") }
        painter.move(to: .init(width: 424, height: 186, scale: 2))
        let first = try #require(await painted.strip(1))
        #expect(first.grown == 0)
        #expect(first.picture.height == 186)
        source.messages.append(StubChat.message(12, "one more"))
        source.changed.send()
        let second = try #require(await painted.strip(2))
        #expect(second.grown > 20 && second.grown < 60)
        #expect(second.picture.height == 186 + second.grown)
    }

    @MainActor @Test func aBurstOfMessagesMovesTheChatByItsPlaceAtMost() async throws {
        let source = StubChat(), painted = Painted()
        let painter = FloatingChatPainter(source: source, images: NoPictures()) { painted.strips.append($0) }
        defer { painter.stop() }
        source.messages = [StubChat.message(0, "hi")]
        painter.move(to: .init(width: 424, height: 186, scale: 2))
        _ = await painted.strip(1)
        source.messages = (0..<10).map { StubChat.message($0, "message number \($0)") }
        source.changed.send()
        let strip = try #require(await painted.strip(2))
        #expect(strip.grown == 186)
    }

    @MainActor @Test func aRemovedMessageIsNotDrawn() async throws {
        let source = StubChat(), painted = Painted()
        let painter = FloatingChatPainter(source: source, images: NoPictures()) { painted.strips.append($0) }
        defer { painter.stop() }
        painter.move(to: .init(width: 424, height: 186, scale: 2))
        let empty = try #require(await painted.strip(1))
        source.messages = [StubChat.message(0, "gone", moderation: .deleted)]
        source.changed.send()
        let strip = try #require(await painted.strip(2))
        #expect(strip.grown == 0)
        #expect(luma(of: strip.picture) == luma(of: empty.picture))
        source.messages = [StubChat.message(0, "here")]
        source.changed.send()
        let shown = try #require(await painted.strip(3))
        #expect(luma(of: shown.picture) != luma(of: empty.picture))
    }

    private func luma(of picture: PlanarPicture) -> Int {
        guard let buffer = try? frame(picture.width, picture.height), let planes = VideoPlanes(buffer) else { return 0 }
        picture.put(into: planes, x: 0, y: 0, rows: 0..<picture.height, columns: 0..<picture.width)
        return (0..<picture.height).reduce(0) { sum, y in (0..<picture.width).reduce(sum) { $0 + Int(planes.luma[y * planes.lumaRowBytes + $1]) } }
    }

    @Test func aStripHoldsTheRowsItIsCutFrom() throws {
        let whole = try frame(16, 32), from = try #require(VideoPlanes(whole))
        for row in 0..<32 { memset(from.luma + row * from.lumaRowBytes, Int32(row), 16) }
        for row in 0..<16 { memset(from.chroma + row * from.chromaRowBytes, Int32(100 + row), 16) }
        let cut = try frame(16, 8), to = try #require(VideoPlanes(cut))
        to.put(rows: 12..<20, of: from)
        #expect((0..<8).map { to.luma[$0 * to.lumaRowBytes + 15] } == Array(12..<20))
        #expect((0..<4).map { to.chroma[$0 * to.chromaRowBytes + 15] } == Array(106..<110))
    }

    @MainActor @Test func aWindowOpensWideUntilTheViewerMakesItSmaller() throws {
        let name = "FloatingWindowSizeTests", defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let size = FloatingWindowSize(defaults: defaults)
        #expect(size.opensWide && size.widest == nil)
        size.rested(at: CGSize(width: 212, height: 212), afterOpeningWide: false)
        #expect(size.opensWide)
        size.rested(at: CGSize(width: 397, height: 149), afterOpeningWide: true)
        #expect(size.opensWide && size.widest == 397)
        size.rested(at: CGSize(width: 380, height: 380), afterOpeningWide: false)
        #expect(size.opensWide)
        size.rested(at: CGSize(width: 93, height: 93), afterOpeningWide: true)
        #expect(size.widest == 397)
        size.rested(at: CGSize(width: 271, height: 102), afterOpeningWide: false)
        #expect(!size.opensWide && size.widest == 397)
        size.rested(at: CGSize(width: 397, height: 149), afterOpeningWide: false)
        #expect(size.opensWide)
        defaults.set(93.0, forKey: "floatingWindow.widest")
        #expect(size.widest == nil)
    }

    @Test func theChatGoesBelowUnlessTheViewerSaysOtherwise() {
        var settings = Settings.default
        #expect(settings.floatingChat == .below)
        settings.floatingChat = .off
        #expect(settings.floatingChat.arrangement == nil)
        settings.floatingChat = .beside
        #expect(settings.floatingChat.arrangement == .beside)
        settings.floatingChat = .below
        #expect(settings.pictureInPictureChat == nil)
        settings.pictureInPictureChat = "something newer"
        #expect(settings.floatingChat == .below)
    }
}

@MainActor
private final class Painted {
    var strips: [FloatingCompositor.Strip] = []

    /// The picture with this number, waited for two seconds at most.
    func strip(_ number: Int) async -> FloatingCompositor.Strip? {
        for _ in 0..<100 where strips.count < number { try? await Task.sleep(for: .milliseconds(20)) }
        return strips.count >= number ? strips[number - 1] : nil
    }
}

@MainActor
private final class StubChat: FloatingChatSource {
    let changed = PassthroughSubject<Void, Never>()
    var messages: [ChatMessage] = []
    var floatingChanges: AnyPublisher<Void, Never> { changed.eraseToAnyPublisher() }
    var floatingLook: FloatingChatLook { FloatingChatLook(traits: UITraitCollection(userInterfaceStyle: .dark), catalog: EmoteCatalog(), badges: BadgeCatalog(), login: nil) }

    func floatingMessages(_ count: Int) async -> [ChatMessage] { Array(messages.suffix(count)) }

    static func message(_ number: Int, _ text: String, moderation: ModerationState = .visible) -> ChatMessage {
        var message = ChatMessage(
            id: "m\(number)", channelID: "c", timestamp: Date(timeIntervalSince1970: Double(number)),
            author: ChatUser(id: "7", login: "u7", displayName: "U7"), fragments: [.text(text)]
        )
        message.moderation = moderation
        return message
    }
}

private struct NoPictures: ImageLoading {
    func image(for url: URL, targetScale: CGFloat) async -> UIImage? { nil }
    func emoteImage(for emote: Emote, scale: EmoteScale) async -> UIImage? { nil }
    func badgeImage(for badge: Badge, scale: EmoteScale) async -> UIImage? { nil }
    func prefetch(_ urls: [URL]) {}
    func cachedImage(for url: URL) -> UIImage? { nil }
    func stillImage(for url: URL, targetScale: CGFloat) async -> UIImage? { nil }
    func earlierPreview(for url: URL) -> UIImage? { nil }
}
