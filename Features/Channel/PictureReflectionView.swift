import AVFoundation
import EmbrCore
import MidgarCore
import UIKit

/// What a player shows, for the strip above it, and where that stands in the strip's own coordinates.
enum ReflectedPicture {
    case stream(AVPlayerItem, CGRect)
    case still(UIImage, CGRect)
    case nothing
    /// The player is between two pictures, so what was reflected last stays.
    case unchanged
}

/// The strip between the player and the top of the screen: the picture under it upside down, as blurred as behind thick
/// glass, following the stream as it plays. It paints a small picture of its own from the stream's frames and touches
/// neither the player's layer nor anything over it: in the build that copied the player's layer and laid glass over it, the
/// stream stayed black on an iPhone until the app was moved or a screenshot was taken.
final class PictureReflectionView: UIView {
    /// Asked for with every step.
    var picture: () -> ReflectedPicture = { .nothing }

    private let painter = ReflectionPainter()
    private var link: CADisplayLink?
    private var taken: (item: AVPlayerItem, output: AVPlayerItemVideoOutput)?
    private var still: UIImage?
    private var isPainting = false
    private var isAppActive = UIApplication.shared.applicationState != .background

    override var isHidden: Bool {
        didSet { settle() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        backgroundColor = .black
        layer.contentsGravity = .resize
        layer.magnificationFilter = .linear
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appRests), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appIsBack), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(powerChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        settle()
    }

    @objc private func appRests() {
        isAppActive = false
        settle()
    }

    @objc private func appIsBack() {
        isAppActive = true
        settle()
    }

    @objc nonisolated private func powerChanged() {
        DispatchQueue.main.async { [weak self] in self?.setPace() }
    }

    /// Runs only while somebody can see it.
    private func settle() {
        let runs = window != nil && !isHidden && isAppActive
        guard runs != (link != nil) else { return }
        guard runs else {
            link?.invalidate()
            link = nil
            letGo()
            return painter.report()
        }
        let link = CADisplayLink(target: self, selector: #selector(step))
        self.link = link
        setPace()
        link.add(to: .main, forMode: .common)
    }

    private func setPace() {
        let rate: Float = ProcessInfo.processInfo.isLowPowerModeEnabled ? 15 : 30
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
    }

    @objc private func step() {
        guard !isPainting, bounds.width > 0, bounds.height > 0 else { return }
        let source: ReflectionPainter.Source
        switch picture() {
        case .stream(let item, let frame):
            still = nil
            source = .output(Handed(output(of: item)), place(of: frame))
        case .still(let image, let frame):
            letGo()
            source = image === still ? .same(place(of: frame)) : image.cgImage.map { .still($0, place(of: frame)) } ?? .dark
            still = image
        case .nothing:
            letGo()
            still = nil
            source = .dark
        case .unchanged:
            letGo()
            source = .same(nil)
        }
        isPainting = true
        painter.paint(source, shape: bounds.height / bounds.width, isCalm: Motion.reduced) { [weak self] image in
            guard let self else { return }
            isPainting = false
            if let image { layer.contents = image }
        }
    }

    private func place(of frame: CGRect) -> PictureReflection.Place {
        let width = bounds.width
        return .init(x: frame.minX / width, y: (frame.minY - bounds.maxY) / width, width: frame.width / width, height: frame.height / width)
    }

    /// The stream's frames, asked for once an item plays, so its picture on the page never waits for them.
    private func output(of item: AVPlayerItem) -> AVPlayerItemVideoOutput {
        if let taken, taken.item === item, item.outputs.contains(taken.output) { return taken.output }
        letGo()
        let output = AVPlayerItemVideoOutput(outputSettings: ReflectionPainter.outputSettings(for: item.presentationSize))
        output.suppressesPlayerRendering = false
        item.add(output)
        taken = (item, output)
        return output
    }

    private func letGo() {
        guard let taken else { return }
        taken.item.remove(taken.output)
        self.taken = nil
    }
}

/// Paints the strip on a queue of its own.
nonisolated final class ReflectionPainter: @unchecked Sendable {
    enum Source: Sendable {
        case output(Handed<AVPlayerItemVideoOutput>, PictureReflection.Place)
        case still(CGImage, PictureReflection.Place)
        /// The last frame, which may stand somewhere else now.
        case same(PictureReflection.Place?)
        case dark
    }

    private static let width = 192
    private static let lead = 1.0 / 60
    /// The strip goes over from frame to frame so softly that ten a second are enough, and taking one is most of its work.
    private static let frameStep = 1.0 / 11
    /// How long the strip takes to get most of the way to a new frame, in seconds; far longer for a viewer who wants less
    /// motion.
    private static let ease = 0.14
    private static let calmEase = 0.5

    private let queue = DispatchQueue(label: "com.guitaripod.embr.reflection", qos: .userInitiated)
    private var reflection: PictureReflection?
    private var shape = 0.0
    private var place: PictureReflection.Place?
    private var frame: CVPixelBuffer?
    private var steppedAt = 0.0
    private var takenAt = 0.0
    private var tally = (frames: 0, painted: 0, seconds: 0.0, worst: 0.0, processor: 0.0)

    /// Small frames of the picture's own shape, blue first.
    static func outputSettings(for size: CGSize) -> [String: any Sendable] {
        let ratio = size.width > 0 && size.height > 0 ? size.height / size.width : 9.0 / 16
        return [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: max(16, min(2 * width, Int((Double(width) * ratio / 2).rounded()) * 2)),
        ]
    }

    /// Takes one step toward `source` and hands over the strip, or nil if nothing moved.
    func paint(_ source: Source, shape: Double, isCalm: Bool, done: @escaping @MainActor (CGImage?) -> Void) {
        queue.async { [self] in
            let began = CACurrentMediaTime(), processor = Self.processorTime()
            let image = step(to: source, shape: shape, isCalm: isCalm, at: began)
            let spent = CACurrentMediaTime() - began
            tally.processor += Self.processorTime() - processor
            if image != nil {
                tally.painted += 1
                tally.seconds += spent
                tally.worst = max(tally.worst, spent)
            }
            DispatchQueue.main.async { done(image) }
        }
    }

    /// What it has cost since it was last asked, for the log.
    func report() {
        queue.async { [self] in
            guard tally.painted > 0 else { return }
            let mean = String(format: "%.2f", tally.seconds / Double(tally.painted) * 1000), worst = String(format: "%.1f", tally.worst * 1000)
            let processor = String(format: "%.2f", tally.processor / Double(tally.painted) * 1000)
            MidgarLog.info("picture's reflection: \(tally.painted) strips of \(tally.frames) frames, \(mean) ms each, \(worst) ms at worst, \(processor) ms of processor", category: .playback)
            tally = (0, 0, 0, 0, 0)
        }
    }

    /// What this thread has worked so far, in seconds, without its waits for a frame.
    private static func processorTime() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9
    }

    private func step(to source: Source, shape: Double, isCalm: Bool, at now: Double) -> CGImage? {
        var isNew = take(source, at: now)
        if reflection == nil || shape != self.shape {
            self.shape = shape
            reflection = PictureReflection(shape: shape)
            isNew = true
        }
        if isNew { follow() }
        let ease = isCalm ? Self.calmEase : Self.ease
        let share = Float(1 - exp(-min(0.2, now - steppedAt) / ease))
        steppedAt = now
        guard reflection?.step(by: share) == true || isNew else { return nil }
        return reflection.flatMap(Self.image)
    }

    /// Whether there is something new to follow.
    private func take(_ source: Source, at now: Double) -> Bool {
        switch source {
        case .output(let output, let place):
            let moved = place != self.place
            self.place = place
            guard now - takenAt >= Self.frameStep, let newest = Self.newest(of: output.value, at: now) else { return moved }
            frame = newest
            takenAt = now
            tally.frames += 1
            return true
        case .still(let image, let place):
            frame = Self.small(image)
            self.place = place
            return true
        case .same(let place):
            guard let place, place != self.place else { return false }
            self.place = place
            return true
        case .dark:
            guard frame != nil else { return false }
            frame = nil
            return true
        }
    }

    private static func newest(of output: AVPlayerItemVideoOutput, at now: Double) -> CVPixelBuffer? {
        let time = output.itemTime(forHostTime: now + lead)
        guard time.isNumeric, output.hasNewPixelBuffer(forItemTime: time) else { return nil }
        return output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
    }

    private func follow() {
        guard let frame, let place else {
            reflection?.goDark()
            return
        }
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(frame) else { return }
        let height = CVPixelBufferGetHeight(frame), stride = CVPixelBufferGetBytesPerRow(frame)
        let bytes = UnsafeRawBufferPointer(start: start, count: height * stride)
        reflection?.follow(.init(bytes: bytes, width: CVPixelBufferGetWidth(frame), height: height, bytesPerRow: stride), at: place)
    }

    /// The stream's preview picture as small as its frames come.
    private static func small(_ image: CGImage) -> CVPixelBuffer? {
        guard image.width > 0 else { return nil }
        let height = max(1, width * image.height / image.width)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &made)
        guard let made else { return nil }
        CVPixelBufferLockBaseAddress(made, [])
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(made), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: colors, bitmapInfo: bitmap
        )
        context?.interpolationQuality = .medium
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return made
    }

    private static let colors = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let bitmap = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    private static func image(of reflection: PictureReflection) -> CGImage? {
        let columns = PictureReflection.columns
        guard let data = CGDataProvider(data: Data(reflection.pixels()) as CFData) else { return nil }
        return CGImage(
            width: columns, height: reflection.rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
            space: colors, bitmapInfo: CGBitmapInfo(rawValue: bitmap), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
