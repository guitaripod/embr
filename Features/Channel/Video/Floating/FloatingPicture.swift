import AVKit
import EmbrCore
import MidgarCore
import UIKit

/// A stream's picture together with its chat, for picture in picture. The system floats whatever a sample buffer layer
/// shows, so while the picture floats this draws every frame of the stream, the newest messages and the subtitles into one.
///
/// On the page its layer stands behind the player with nothing in it, so the player's is the only video there. It takes
/// frames only from the moment the viewer leaves until the player's own layer is back, and draws its first picture, black
/// if need be, as the window is asked for.
@MainActor
final class FloatingPicture: NSObject {
    final class Stage: UIView {
        private final class Screen: UIView {
            override static var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        }

        private var screen = Screen()
        var displayLayer: AVSampleBufferDisplayLayer { screen.layer as! AVSampleBufferDisplayLayer }

        /// Puts a new layer in the place of the one before.
        func renew() {
            screen.removeFromSuperview()
            screen = Screen(frame: bounds)
            screen.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            screen.backgroundColor = .black
            displayLayer.videoGravity = .resizeAspect
            displayLayer.preventsDisplaySleepDuringVideoPlayback = false
            addSubview(screen)
        }

        /// Has a window that is a strip grow to `shape`. The system reads a window's shape from the picture, and one that
        /// changes from a strip to a square first stands shrunk in the strip's middle until the window follows. Where a
        /// picture fills its layer the layer's own shape counts, so this makes the window grow around a picture that keeps
        /// its width.
        func grow(to shape: CGFloat) {
            guard shape > 0, !bounds.isEmpty else { return }
            place(AVMakeRect(aspectRatio: CGSize(width: shape, height: 1), insideRect: bounds), .resizeAspectFill)
        }

        /// The picture gives the window its shape again, and the layer goes with its page.
        func restOnPicture() {
            guard displayLayer.videoGravity != .resizeAspect else { return }
            place(bounds, .resizeAspect)
            screen.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }

        private func place(_ frame: CGRect, _ gravity: AVLayerVideoGravity) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            screen.autoresizingMask = []
            displayLayer.videoGravity = gravity
            screen.frame = frame
            CATransaction.commit()
        }
    }

    /// What the window's own buttons do, which the page knows.
    struct Buttons {
        let play: () -> Void
        let pause: () -> Void
        let skip: (TimeInterval) -> Void
    }

    let stage = Stage()
    var buttons: Buttons?
    /// Where the chat goes while there is one.
    var arrangement: FloatingLayout.Arrangement {
        didSet { if arrangement != oldValue { settle() } }
    }

    private(set) var isRunning = false
    private(set) weak var chat: FloatingChatSource?
    private weak var player: AVPlayer?
    private let compositor: FloatingCompositor
    private let answers: Answers
    private let images: ImageLoading
    private var painter: FloatingChatPainter?
    private var layout: FloatingLayout
    private var output: AVPlayerItemVideoOutput?
    private var item: AVPlayerItem?
    private var shape: NSKeyValueObservation?
    private var caption: SubtitlePainter?
    private var settling: DispatchWorkItem?
    private var reports: Timer?
    private var processorTime = 0.0
    private var isDark = false
    /// The window is on its way back to its page, where the chat stands by itself.
    var isLanding = false {
        didSet { if isLanding != oldValue { settle() } }
    }

    /// The app closes the window itself, for its page or for the sound alone. The system then pauses the stream as if the
    /// viewer had closed it, which they did not.
    var isCalledBack = false

    /// Where a window that opens wide has got to: a strip until it is open, then growing until its size holds still.
    private enum Opening {
        case strip
        case growing
        case over
    }

    private var opening = Opening.over
    private var opensSince: CFTimeInterval = 0
    private var stripWidth: CGFloat = 0
    private let windowSize = FloatingWindowSize()
    /// The window's size in points once the system has said it, kept for the next one.
    private static var lastSize: [FloatingLayout.Arrangement: CGSize] = [:]
    /// How wide the system opens the window, before it has said so itself.
    private static func usualWidth(_ arrangement: FloatingLayout.Arrangement) -> CGFloat {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        return arrangement == .beside ? (isPad ? 353 : 271) : (isPad ? 240 : 212)
    }

    /// How wide the widest window is, before there was one: on a phone nearly as wide as the screen.
    private static func usualWidest(on screen: UIScreen?) -> CGFloat {
        guard UIDevice.current.userInterfaceIdiom == .phone, let size = screen?.bounds.size else { return 467 }
        return min(size.width, size.height) - 24
    }

    /// A phone with little memory has an old processor, which would not draw a full-width window 60 times a second.
    private static let mostPixels = ProcessInfo.processInfo.physicalMemory < 5_000_000_000 ? 600_000 : FloatingLayout.mostPixels

    private static let settleTime = 0.2
    /// How long a window that should grow may stand smaller than its strip before that is taken for its size.
    private static let growTime = 1.5
    private static let reportEvery: TimeInterval = 60

    init(player: AVPlayer, arrangement: FloatingLayout.Arrangement, images: ImageLoading) {
        self.player = player
        self.arrangement = arrangement
        self.images = images
        layout = FloatingLayout(arrangement, aspect: 16.0 / 9, width: Int(Self.usualWidth(arrangement) * 2))
        compositor = FloatingCompositor(renderer: stage.displayLayer.sampleBufferRenderer, layout: layout)
        answers = Answers()
        super.init()
        answers.picture = self
        stage.isUserInteractionEnabled = false
        settle()
    }

    /// What a new controller floats, on a layer no controller has had before. AVKit leaves a player of its own on the layer
    /// without holding on to it, so a second controller for the same layer reads one that went with the first, and the app
    /// crashes.
    func makeSource() -> AVPictureInPictureController.ContentSource {
        stage.renew()
        compositor.take(stage.displayLayer.sampleBufferRenderer)
        setClock()
        return AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: stage.displayLayer, playbackDelegate: answers)
    }

    /// Whether there is a chat to show.
    private var shown: FloatingLayout.Arrangement { chat == nil || isLanding ? .pictureOnly : arrangement }

    func setChat(_ chat: FloatingChatSource?) {
        guard chat !== self.chat else { return }
        self.chat = chat
        painter?.stop()
        painter = nil
        settle()
    }

    /// Starts to take the stream's frames, before the page goes out of sight.
    func begin() {
        guard !isRunning, let player, player.currentItem != nil else { return }
        isRunning = true
        prepareOpening()
        processorTime = Self.processorTimeUsed()
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        settle()
        follow(player.currentItem)
        compositor.start()
        reports = Timer.scheduledTimer(withTimeInterval: Self.reportEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.report() }
        }
    }

    /// Has the window open wide unless the viewer wants it small.
    private func prepareOpening() {
        guard shown != .pictureOnly, windowSize.opensWide else { return opening = .over }
        opening = .strip
        stripWidth = 0
        let width = windowSize.widest ?? Self.usualWidest(on: stage.window?.screen)
        Self.lastSize[shown] = CGSize(width: width, height: width / FloatingLayout.shape(of: shown, aspect: aspect))
    }

    /// The system begins to open the window, with the picture in it from now on.
    func opens() {
        isCalledBack = false
        opensSince = CACurrentMediaTime()
        begin()
    }

    /// The window is open, so it gets its whole height. Before that it would only keep the strip's own.
    func opened() {
        guard opening == .strip else { return }
        opening = .growing
        stage.grow(to: CGFloat(layout.width) / CGFloat(layout.height))
        compositor.show(only: nil)
        MidgarLog.info("PiP with chat opened as a strip for \(Int((CACurrentMediaTime() - opensSince) * 1000)) ms", category: .playback)
    }

    /// Told once the layer has a picture on it, or after half a second without one.
    func whenShown(_ act: @escaping () -> Void) {
        Task {
            for _ in 0..<60 where !stage.displayLayer.isReadyForDisplay { try? await Task.sleep(for: .milliseconds(8)) }
            act()
        }
    }

    /// Stops once the player shows the stream itself again, and lets go of everything it drew.
    func end() {
        guard isRunning else { return }
        report()
        isRunning = false
        opening = .over
        stage.restOnPicture()
        settling?.cancel()
        settling = nil
        compositor.show(only: nil)
        reports?.invalidate()
        reports = nil
        painter?.stop()
        painter = nil
        caption = nil
        compositor.stop()
        compositor.forget()
        dropOutput()
        item = nil
        shape = nil
        player?.audiovisualBackgroundPlaybackPolicy = .automatic
        compositor.clear()
    }

    /// The player has another item, for a new session of the stream, another quality or another moment.
    func follow(_ item: AVPlayerItem?) {
        guard isRunning, item !== self.item else { return }
        dropOutput()
        self.item = item
        shape = item?.observe(\.presentationSize, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.settle() }
        }
        settle()
        takeOutput()
        tellPlayback()
    }

    /// Nobody can see the window of a locked device, so it rests, and the stream goes on as sound.
    func setDark(_ dark: Bool) {
        guard dark != isDark else { return }
        isDark = dark
        guard isRunning else { return }
        MidgarLog.info("PiP with chat \(dark ? "rests while the device is locked" : "draws again")", category: .playback)
        guard dark else {
            compositor.start()
            settle()
            return takeOutput()
        }
        dropOutput()
        compositor.stop()
        painter?.stop()
        painter = nil
    }

    /// Tells the system that the stream plays, stands still or has another length. It asks beforehand too, since it opens a
    /// window by itself only for a stream that plays.
    func tellPlayback() {
        setClock()
        controller?.invalidatePlaybackState()
    }

    /// Sets the window's clock right after a jump the player says nothing about.
    func keepTime(_ seconds: TimeInterval) {
        guard hasEnd, let clock = stage.displayLayer.controlTimebase, abs(CMTimebaseGetTime(clock).seconds - seconds) > 0.8 else { return }
        tellPlayback()
    }

    weak var controller: AVPictureInPictureController? {
        didSet {
            wasMadeStanding = stands
            tellPlayback()
        }
    }
    /// Whether the stream stood still when picture in picture was made for it.
    private(set) var wasMadeStanding = false

    /// The window's size in points, however far the viewer has pinched it.
    fileprivate func windowBecame(_ size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        if opening == .strip { return stripWidth = size.width }
        let isOnItsWay = opening == .growing && max(size.width, size.height) < stripWidth * 0.9
        if !isLanding, opening == .over { Self.lastSize[shown] = size }
        settling?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.windowRested(at: size) }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (isOnItsWay ? Self.growTime : Self.settleTime), execute: work)
    }

    /// The window has held still for a moment, so this is its size and not a step on the way to it.
    private func windowRested(at size: CGSize) {
        if isRunning, !isLanding, shown != .pictureOnly, controller?.isPictureInPictureActive == true {
            let isNew = opening == .growing
            opening = .over
            stage.restOnPicture()
            Self.lastSize[shown] = size
            windowSize.rested(at: size, afterOpeningWide: isNew)
            if isNew { MidgarLog.info("PiP with chat opened \(Int(size.width)) by \(Int(size.height)) points", category: .playback) }
        }
        settle()
    }

    /// The stream's width over its height.
    private var aspect: CGFloat {
        let shape = item?.presentationSize ?? player?.currentItem?.presentationSize ?? .zero
        return shape.height > 0 ? shape.width / shape.height : 16.0 / 9
    }

    /// Works out how large everything is for the window as it stands, and draws anew what has another size.
    private func settle() {
        let scale = stage.window?.screen.scale ?? stage.traitCollection.displayScale.nonZero ?? 3
        let width = Self.lastSize[shown]?.width ?? Self.usualWidth(shown)
        let next = FloatingLayout(shown, aspect: aspect, width: Int(width * scale), mostPixels: Self.mostPixels)
        let isNew = next != layout
        layout = next
        if isNew { compositor.take(next) }
        compositor.show(only: opening == .strip ? next.opening : nil)
        if isNew {
            caption = nil
            if isRunning, !isDark { takeOutput() }
        }
        guard isRunning, !isDark, let box = next.chat, let chat else { return }
        let painter = painter ?? FloatingChatPainter(source: chat, images: images) { [compositor] in compositor.take($0) }
        self.painter = painter
        painter.move(to: .init(width: box.width, height: box.height, scale: zoom))
    }

    /// Has the player hand over frames of the picture's size. The output before stays until the new one has its first.
    private func takeOutput() {
        guard isRunning, !isDark, let item else { return }
        let old = output, new = AVPlayerItemVideoOutput(outputSettings: FloatingCompositor.outputSettings(for: layout.picture))
        new.suppressesPlayerRendering = false
        item.add(new)
        output = new
        let drop = Handed((item: item, output: old)), since = CACurrentMediaTime(), isFirst = old == nil
        compositor.take(new) {
            if let output = drop.value.output { MainActor.assumeIsolated { drop.value.item.remove(output) } }
            guard isFirst else { return }
            MidgarLog.info("PiP with chat has its first frame after \(Int((CACurrentMediaTime() - since) * 1000)) ms", category: .playback)
        }
    }

    private func dropOutput() {
        guard let item, output != nil else { return }
        for case let output as AVPlayerItemVideoOutput in item.outputs { item.remove(output) }
        output = nil
    }

    /// The window's clock. Past broadcasts have a beginning and an end, which the window shows as a bar with where the
    /// picture is on it. A live stream only needs the clock to run: iOS 18 takes from it whether the stream plays,
    /// and looks again only after a pause, so the clock runs on while the stream loads.
    private func setClock() {
        guard let player else { return }
        let layer = stage.displayLayer
        if layer.controlTimebase == nil {
            var made: CMTimebase?
            CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &made)
            layer.controlTimebase = made
        }
        guard let clock = layer.controlTimebase else { return }
        CMTimebaseSetTime(clock, time: hasEnd ? player.currentTime() : CMClockGetTime(CMClockGetHostTimeClock()))
        CMTimebaseSetRate(clock, rate: stands ? 0 : Double(player.rate))
    }

    private var hasEnd: Bool { player?.currentItem?.duration.isNumeric == true }

    fileprivate var range: CMTimeRange {
        guard hasEnd, let item = player?.currentItem else { return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
        return CMTimeRange(start: .zero, duration: item.duration)
    }

    fileprivate var stands: Bool { player?.timeControlStatus == .paused }

    private func report() {
        let painted = painter?.readTally() ?? .init(), size = "\(layout.width)x\(layout.height)"
        let used = Self.processorTimeUsed(), processor = used - processorTime
        processorTime = used
        compositor.readTally { tally in
            let time = max(CACurrentMediaTime() - tally.since, 0.001), frames = Double(max(tally.frames, 1))
            let pictures = "\(Self.rounded(Double(tally.frames) / time)) pictures a second of \(size), \(Self.rounded(Double(tally.fromStream) / time)) of them new from the stream"
            let cost = "\(Self.rounded(tally.seconds / frames * 1000)) ms each, worst \(Self.rounded(tally.worst * 1000)), \(tally.failures) failures"
            let chat = "chat drawn \(painted.pictures) times, \(Self.rounded(painted.seconds / Double(max(painted.pictures, 1)) * 1000)) ms each, worst \(Self.rounded(painted.worst * 1000))"
            let share = "\(Self.rounded(processor / time * 100)) % of a processor core"
            MidgarLog.info("PiP with chat: \(pictures), \(cost); \(chat); \(share), thermal=\(ProcessInfo.processInfo.thermalState.rawValue)", category: .playback)
        }
    }

    /// How many seconds the app has kept a processor core busy since its launch.
    private static func processorTimeUsed() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private nonisolated static func rounded(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}

extension FloatingPicture {
    /// The height of the stream's own part of the window in points, which subtitles are sized by; nil while nothing floats.
    var pictureSize: CGSize? {
        guard isRunning else { return nil }
        let zoom = zoom
        return CGSize(width: CGFloat(layout.picture.width) / zoom, height: CGFloat(layout.picture.height) / zoom)
    }

    private var zoom: CGFloat {
        CGFloat(layout.width) / (Self.lastSize[shown]?.width ?? Self.usualWidth(shown))
    }

    /// Lays subtitles over the picture, or takes them away with nil.
    func write(_ painter: SubtitlePainter?, onTop: Bool) {
        let painter = painter.flatMap { $0.blocks.isEmpty ? nil : $0 }
        guard painter != caption else { return }
        caption = painter
        guard let painter else { return compositor.take(FloatingCompositor.Caption?.none) }
        let zoom = zoom, size = painter.size, box = layout.picture
        let width = Self.even(size.width * zoom), height = Self.even(size.height * zoom)
        let inset = Self.even(CGFloat(box.height) * 0.03 - painter.bleed * zoom)
        let picture = PlanarPicture(width: width, height: height, isOpaque: false) { context in
            UIGraphicsPushContext(context)
            context.scaleBy(x: zoom, y: zoom)
            painter.draw(in: CGRect(origin: .zero, size: size))
            UIGraphicsPopContext()
        }
        compositor.take(picture.map {
            FloatingCompositor.Caption(picture: $0, x: Self.even(CGFloat(box.width - width) / 2), y: onTop ? inset : box.height - inset - height)
        })
    }

    private static func even(_ length: CGFloat) -> Int {
        Int((length / 2).rounded(.up)) * 2
    }
}

/// Answers the window's questions and buttons. The content source holds on to it, so it holds the picture weakly.
private final class Answers: NSObject, @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
    @MainActor weak var picture: FloatingPicture?

    @MainActor func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        guard let picture, playing || !picture.isCalledBack else { return }
        playing ? picture.buttons?.play() : picture.buttons?.pause()
    }

    @MainActor func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        picture?.range ?? CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    @MainActor func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        picture?.stands ?? true
    }

    @MainActor func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        picture?.windowBecame(CGSize(width: CGFloat(newRenderSize.width), height: CGFloat(newRenderSize.height)))
    }

    @MainActor func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        picture?.buttons?.skip(skipInterval.seconds)
        completionHandler()
    }
}

private extension CGFloat {
    var nonZero: CGFloat? { self > 0 ? self : nil }
}
