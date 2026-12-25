import SDWebImage
import UIKit

/// An animated emote drawn frame by frame at the size it has in the floating chat, read ahead off the main thread.
nonisolated final class EmoteReel: @unchecked Sendable {
    /// An emote with more frames shows the first of them.
    private static let mostFrames = 90
    private static let queue = DispatchQueue(label: "com.guitaripod.embr.floating.emotes", qos: .utility)

    let width: Int
    let height: Int
    private let lock = NSLock()
    private var frames: [PlanarPicture] = []
    private var ends: [Double] = []
    private var isComplete = false

    /// - Parameter width: the emote's box in pixels, even, which the picture is fitted into.
    init(_ image: SDAnimatedImage, width: Int, height: Int) {
        self.width = width
        self.height = height
        Self.queue.async { [weak self] in
            for index in 0..<min(Int(image.animatedImageFrameCount), Self.mostFrames) {
                guard let self else { return }
                self.add(image, at: UInt(index))
            }
            self?.finish()
        }
    }

    private func add(_ image: SDAnimatedImage, at index: UInt) {
        autoreleasepool {
            guard let frame = image.animatedImageFrame(at: index)?.cgImage,
                  let picture = Self.draw(frame, width: width, height: height) else { return }
            let time = max(image.animatedImageDuration(at: index), 0.02)
            lock.withLock {
                frames.append(picture)
                ends.append((ends.last ?? 0) + time)
            }
        }
    }

    private func finish() {
        lock.withLock { isComplete = true }
    }

    private static func draw(_ frame: CGImage, width: Int, height: Int) -> PlanarPicture? {
        PlanarPicture(width: width, height: height, isOpaque: false) { context in
            context.draw(upright: frame, in: CGRect(x: 0, y: 0, width: width, height: height).fitting(CGSize(width: frame.width, height: frame.height)))
        }
    }

    var byteCount: Int {
        lock.withLock { frames.reduce(0) { $0 + $1.byteCount } }
    }

    /// The frame that shows at `time`, the first one until all of them are read.
    func frame(at time: Double) -> PlanarPicture? {
        lock.withLock {
            guard isComplete, let length = ends.last, length > 0 else { return frames.first }
            let moment = time.truncatingRemainder(dividingBy: length)
            return frames[ends.firstIndex { moment < $0 } ?? 0]
        }
    }
}

nonisolated extension CGContext {
    /// Draws an image the right way up in a context whose origin is in the upper left corner.
    func draw(upright image: CGImage, in rect: CGRect) {
        saveGState()
        translateBy(x: rect.minX, y: rect.maxY)
        scaleBy(x: 1, y: -1)
        interpolationQuality = .high
        draw(image, in: CGRect(origin: .zero, size: rect.size))
        restoreGState()
    }
}

nonisolated extension CGRect {
    /// The largest rectangle of the shape of `size` in the middle of this one.
    func fitting(_ size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return self }
        let scale = min(width / size.width, height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: midX - fitted.width / 2, y: midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }
}
