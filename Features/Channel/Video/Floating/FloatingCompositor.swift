import AVFoundation
import EmbrCore
import QuartzCore

/// Puts the frames of a playing stream, its chat and its subtitles into one picture after another for picture in picture.
/// It works on a queue of its own and on the processor alone, because an app out of sight may not use the graphics chip.
nonisolated final class FloatingCompositor: @unchecked Sendable {
    /// The chat as it stands now, higher than its place by the rows that are new, which it moves up by.
    struct Strip: Sendable {
        struct Sprite: Sendable {
            let reel: EmoteReel
            let x: Int
            let y: Int
        }

        let picture: PlanarPicture
        let sprites: [Sprite]
        /// How many pixels of new rows are at its foot.
        let grown: Int
    }

    struct Caption: Sendable {
        let picture: PlanarPicture
        let x: Int
        let y: Int
    }

    /// What the work has cost since it was last asked, for the log.
    struct Tally: Sendable {
        var frames = 0
        var fromStream = 0
        var seconds = 0.0
        var worst = 0.0
        var failures = 0
        var since = CACurrentMediaTime()
    }

    /// A frame's own attributes, so that AVPlayer hands over the size and the colors that are drawn into it.
    static func outputSettings(for box: FloatingLayout.Box) -> [String: any Sendable] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            kCVPixelBufferWidthKey as String: box.width,
            kCVPixelBufferHeightKey as String: box.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
    }

    /// How long new rows take to move up.
    static let scrollTime = 0.22
    private static let rate = 60.0
    /// How often emotes move while the stream has no new frame.
    private static let emoteStep = 1.0 / 20
    /// How far ahead of now a frame is asked for, since it is on screen with the next refresh.
    private static let lead = 1.0 / 60

    private let queue = DispatchQueue(label: "com.guitaripod.embr.floating", qos: .userInteractive)
    private var renderer: AVSampleBufferVideoRenderer
    private var timer: DispatchSourceTimer?
    private var layout: FloatingLayout
    private var output: AVPlayerItemVideoOutput?
    private var nextOutput: AVPlayerItemVideoOutput?
    private var onTurn: (@Sendable () -> Void)?
    private var frame: CVPixelBuffer?
    private var strip: Strip?
    private var scrollsSince = 0.0
    private var caption: Caption?
    private var isStale = true
    private var composedAt = 0.0
    private var pool: (pool: CVPixelBufferPool, format: CMVideoFormatDescription, layout: FloatingLayout)?
    private var tally = Tally()

    init(renderer: AVSampleBufferVideoRenderer, layout: FloatingLayout) {
        self.renderer = renderer
        self.layout = layout
    }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            isStale = true
            tally = Tally()
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(deadline: .now(), repeating: 1 / Self.rate, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            output = nil
            nextOutput = nil
            onTurn = nil
        }
    }

    /// Lets go of what was drawn, which the next start draws anew.
    func forget() {
        queue.async { [self] in
            frame = nil
            strip = nil
            caption = nil
            pool = nil
        }
    }

    /// Draws on another layer from the next picture on.
    func take(_ renderer: AVSampleBufferVideoRenderer) {
        let renderer = Handed(renderer)
        queue.async { [self] in
            self.renderer = renderer.value
            isStale = true
        }
    }

    func take(_ layout: FloatingLayout) {
        queue.async { [self] in
            guard layout != self.layout else { return }
            if layout.chat != self.layout.chat { strip = nil }
            self.layout = layout
            caption = nil
            isStale = true
        }
    }

    /// Takes frames from `output` as soon as it has one, and from the one before until then. Told on the main queue when
    /// the one before is no longer needed.
    func take(_ output: AVPlayerItemVideoOutput, onTurn: @escaping @Sendable () -> Void) {
        let output = Handed(output)
        queue.async { [self] in
            nextOutput = output.value
            self.onTurn = onTurn
        }
    }

    func take(_ strip: Strip?) {
        queue.async { [self] in
            self.strip = strip
            scrollsSince = CACurrentMediaTime()
            isStale = true
        }
    }

    func take(_ caption: Caption?) {
        queue.async { [self] in
            self.caption = caption
            isStale = true
        }
    }

    /// Takes the last picture off the screen, so that nothing of it stands behind the player.
    func clear() {
        queue.async { [self] in renderer.flush(removingDisplayedImage: true) }
    }

    func readTally(_ read: @escaping @Sendable (Tally) -> Void) {
        queue.async { [self] in
            read(tally)
            tally = Tally()
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let isNew = takeFrame(at: now)
        let scrolls = strip.map { $0.grown > 0 && now - scrollsSince < Self.scrollTime + 2 / Self.rate } ?? false
        let moves = strip?.sprites.isEmpty == false && now - composedAt >= Self.emoteStep
        guard isNew || isStale || scrolls || moves else { return }
        compose(at: now)
    }

    private func takeFrame(at now: Double) -> Bool {
        if let next = nextOutput, let taken = Self.newest(of: next, at: now) {
            frame = taken
            output = next
            nextOutput = nil
            if let onTurn { DispatchQueue.main.async(execute: onTurn) }
            onTurn = nil
        } else if let output, let taken = Self.newest(of: output, at: now) {
            frame = taken
        } else {
            return false
        }
        tally.fromStream += 1
        return true
    }

    private static func newest(of output: AVPlayerItemVideoOutput, at now: Double) -> CVPixelBuffer? {
        let time = output.itemTime(forHostTime: now + lead)
        guard time.isNumeric, output.hasNewPixelBuffer(forItemTime: time) else { return nil }
        return output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
    }

    private func compose(at now: Double) {
        guard let (pool, format) = readyPool() else { return }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let made else { return tally.failures += 1 }
        CVPixelBufferLockBaseAddress(made, [])
        if let planes = VideoPlanes(made) { draw(into: planes, at: now) }
        CVPixelBufferUnlockBaseAddress(made, [])
        show(made, format, at: now)
        isStale = false
        composedAt = now
        let spent = CACurrentMediaTime() - now
        tally.frames += 1
        tally.seconds += spent
        tally.worst = max(tally.worst, spent)
    }

    private func draw(into planes: VideoPlanes, at now: Double) {
        let picture = layout.picture
        if frame == nil || layout.chat != nil && strip == nil { planes.clear() }
        if let frame {
            CVPixelBufferLockBaseAddress(frame, .readOnly)
            if let taken = VideoPlanes(frame) { planes.put(taken, x: picture.x, y: picture.y, width: picture.width, height: picture.height) }
            CVPixelBufferUnlockBaseAddress(frame, .readOnly)
        }
        if let caption {
            caption.picture.put(into: planes, x: caption.x, y: caption.y, rows: picture.y..<picture.y + picture.height, columns: picture.x..<picture.x + picture.width)
        }
        guard let chat = layout.chat, let strip else { return }
        let rows = chat.y..<chat.y + chat.height, columns = chat.x..<chat.x + chat.width
        let top = chat.y - Self.scrolled(strip.grown, after: now - scrollsSince)
        strip.picture.put(into: planes, x: chat.x, y: top, rows: rows, columns: columns)
        for sprite in strip.sprites {
            sprite.reel.frame(at: now)?.put(into: planes, x: chat.x + sprite.x, y: top + sprite.y, rows: rows, columns: columns)
        }
    }

    /// How many of the new rows' pixels have moved in after `seconds`, slowing down toward the end, always even.
    static func scrolled(_ grown: Int, after seconds: Double) -> Int {
        guard grown > 0, seconds < scrollTime else { return grown }
        let left = 1 - max(seconds, 0) / scrollTime
        return Int(Double(grown) * (1 - left * left * left) / 2) * 2
    }

    private func readyPool() -> (CVPixelBufferPool, CMVideoFormatDescription)? {
        if let pool, pool.layout == layout { return (pool.pool, pool.format) }
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: layout.width,
            kCVPixelBufferHeightKey as String: layout.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        guard let pool else { return nil }
        var sample: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &sample)
        guard let sample else { return nil }
        Self.tag(sample)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: sample, formatDescriptionOut: &format)
        guard let format else { return nil }
        self.pool = (pool, format, layout)
        return (pool, format)
    }

    private static func tag(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }

    private func show(_ buffer: CVPixelBuffer, _ format: CMVideoFormatDescription, at now: Double) {
        Self.tag(buffer)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(seconds: now, preferredTimescale: 90_000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample, let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] else {
            return tally.failures += 1
        }
        attachments.first?[kCMSampleAttachmentKey_DisplayImmediately as String] = true
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            tally.failures += 1
            renderer.flush()
        }
        renderer.enqueue(sample)
    }
}

/// Hands something that is not marked as safe to share to the one queue that uses it from then on.
nonisolated struct Handed<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) { self.value = value }
}
