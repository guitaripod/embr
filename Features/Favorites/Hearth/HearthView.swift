import EmbrCore
import MidgarCore
import MidgarStage
import UIKit

/// A favorite as the hearth knows it: who it is, its picture, and its stream while it is live.
struct HearthEntry: Equatable {
    let id: String
    let login: String
    let name: String
    let avatarURL: URL?
    let stream: LiveStream?

    var member: HearthMember { HearthMember(id: id, viewers: stream?.viewerCount) }
}

/// The top of Favorites: every favorite in one Metal fire (``HearthScene`` on a `MidgarStageView`), drawn at the
/// display's full rate. Live channels burn above the bed, sized by their audience, and a coal that goes live while the
/// page is open catches fire and rises; the rest are coals that fall, roll and pile up on the floor. It is a toy and a
/// soundboard: a tap makes a favorite hop and say something in the streamer's own voice (``HearthSoundboard``), a quick
/// drag picks one up to throw it, a press and hold shows its menu with Open Channel first, a drag through the fire
/// stirs it, and a sideways swipe on it never opens the sidebar. VoiceOver reads each favorite as a button in its
/// place that opens the channel, with Play a Sound among its actions.
///
/// The view is the size of the field; the stage reaches above it by ``rise`` points, behind the navigation bar and
/// the large title up to the top of the screen, so the fire has no top edge on a page scrolled to the top, and
/// stretches further up by ``pull`` while the page is pulled down. It reaches out by ``sides`` as well, under bars that
/// stand beside the page.
@MainActor
final class HearthView: UIView {
    var onOpen: ((HearthEntry) -> Void)?
    var menu: ((HearthEntry) -> UIMenu?)?
    var dragItems: ((HearthEntry) -> [UIDragItem])?
    /// Called with every channel that caught fire in front of the viewer.
    var onIgnite: (([HearthEntry]) -> Void)?

    /// Points the stage reaches above the view.
    var rise: CGFloat = 0 {
        didSet {
            guard abs(rise - oldValue) > 0.5 else { return }
            setNeedsLayout()
        }
    }

    /// Points the stage reaches out to the left and to the right of the view.
    var sides = (left: CGFloat(0), right: CGFloat(0)) {
        didSet {
            guard abs(sides.left - oldValue.left) > 0.5 || abs(sides.right - oldValue.right) > 0.5 else { return }
            setNeedsLayout()
        }
    }

    /// Points a pull down has opened above the page's top. The stage stretches up over them from its foot, a change of
    /// the layer's transform only, so the fire draws no pixels above the screen while the page rests.
    var pull: CGFloat = 0 {
        didSet {
            guard abs(pull - oldValue) > 0.25 else { return }
            stretchIntoPull()
        }
    }

    /// True while the hearth is scrolled out of view, where it holds its last frame and draws nothing.
    var isOutOfSight = false {
        didSet {
            guard isOutOfSight != oldValue else { return }
            updateHolding()
        }
    }

    private var stage: MidgarStageView?
    private var scene: HearthScene?
    private var artwork: HearthArtwork?
    private var requestedStage = false
    private var entries: [String: HearthEntry] = [:]
    private var order: [String] = []
    private var pictureKeys: [String: String] = [:]
    private var labelKeys: [String: String] = [:]
    private var pictureTasks: [String: Task<Void, Never>] = [:]
    private var pictureImages: [String: UIImage] = [:]
    private var lastTouch: (point: CGPoint, time: TimeInterval)?
    private var touchedAt: TimeInterval = 0
    private var pressed: String?
    private var grabbing: String?
    private let grab = UIPanGestureRecognizer()
    private let soundboard = HearthSoundboard()
    private var settleHold: Task<Void, Never>?
    /// Points the fire's glow runs on below the hearth, under the first header, as it fades into the page.
    static let fadeBelow: CGFloat = 40

    private let images: ImageLoading
    private var observers: [NSObjectProtocol] = []

    init(images: ImageLoading = AppContainer.shared.images) {
        self.images = images
        super.init(frame: .zero)
        clipsToBounds = false
        isAccessibilityElement = false
        accessibilityContainerType = .semanticGroup
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (view: HearthView, _) in
            view.updateLook()
        }
        observers = [UIAccessibility.reduceMotionStatusDidChangeNotification, .NSProcessInfoPowerStateDidChange].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.motionOrPowerChanged() }
            }
        }
    }

    /// Asks for the pipelines the first time the hearth is on screen. They are compiled off the main thread (a cold
    /// compile held an iPhone XS's main thread 455 ms when it was done here), and the stage starts once they are ready.
    private func requestStage() {
        guard !requestedStage, HearthRenderer.isSupported else { return }
        requestedStage = true
        let asked = CACurrentMediaTime()
        HearthRenderer.parts { [weak self] parts in
            guard let self, let parts else { return }
            self.start(with: parts, askedAt: asked)
        }
    }

    private func start(with parts: HearthRenderer.Parts, askedAt asked: CFTimeInterval) {
        let began = CACurrentMediaTime()
        let size = SIMD2(Double(max(bounds.width, 1)), Double(max(bounds.height, 1)))
        let scene = HearthScene(parts: parts, size: size) {
            MidgarLog.info("Favorites hearth first frame \(Int((CACurrentMediaTime() - began) * 1000)) ms after its stage was made", category: .ui)
        }
        let stage = MidgarStageView(label: "Favorites hearth", pixelFormat: HearthRenderer.pixelFormat, isOpaque: false) { _, _ in scene }
        guard stage.isRunning else { return }
        self.scene = scene
        self.stage = stage
        artwork = HearthArtwork(parts: parts)
        insertSubview(stage, at: 0)
        HearthSoundboard.prepare()
        setUpGestures()
        setNeedsLayout()
        layoutIfNeeded()
        let waiting = order.compactMap { entries[$0] }
        entries = [:]
        order = []
        show(waiting)
        updateHolding()
        let made = Int((CACurrentMediaTime() - began) * 1000)
        let waited = Int((began - asked) * 1000)
        MidgarLog.info("Favorites hearth made in \(made) ms on the main thread, \(waited) ms after it was asked for", category: .ui)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        pictureTasks.values.forEach { $0.cancel() }
        settleHold?.cancel()
    }

    /// Whether this device can draw the hearth; without Metal the page shows its lists alone.
    var isRunning: Bool { HearthRenderer.isSupported }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let stage {
            let size = CGSize(width: sides.left + bounds.width + sides.right, height: bounds.height + rise + Self.fadeBelow)
            stage.bounds = CGRect(origin: .zero, size: size)
            stage.center = CGPoint(x: -sides.left + size.width / 2, y: -rise + size.height / 2)
            stretchIntoPull()
        }
        if bounds.width > 1, bounds.height > 1 {
            scene?.resize(to: SIMD2(Double(bounds.width), Double(bounds.height)))
        }
        updateLook()
        rebuildLabelsIfNeeded()
    }

    private func stretchIntoPull() {
        guard let stage else { return }
        let height = stage.bounds.height
        guard pull > 0, height > 1 else {
            stage.transform = .identity
            return
        }
        stage.transform = CGAffineTransform(translationX: 0, y: -pull / 2).scaledBy(x: 1, y: (height + pull) / height)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            soundboard.stopAll()
            return
        }
        requestStage()
        updateLook()
        updateHolding()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateLook()
    }

    /// The favorites to burn: the live ones with their streams, then the rest in the order their coals lie, the first
    /// in the middle of the floor.
    func show(_ next: [HearthEntry]) {
        let previous = entries
        entries = Dictionary(next.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        order = next.map(\.id)
        guard let scene else { return }
        let ignited = scene.show(next.map(\.member))
        let ids = Set(order)
        scene.forget(keeping: ids)
        for (id, task) in pictureTasks where !ids.contains(id) {
            task.cancel()
            pictureTasks[id] = nil
        }
        soundboard.keep(only: ids)
        pictureKeys = pictureKeys.filter { ids.contains($0.key) }
        pictureImages = pictureImages.filter { ids.contains($0.key) }
        labelKeys = labelKeys.filter { ids.contains($0.key) }
        for entry in next {
            loadPicture(for: entry)
        }
        rebuildLabelsIfNeeded()
        if previous != entries { refreshHoldUnderReducedMotion() }
        let caught = ignited.compactMap { entries[$0] }
        if !caught.isEmpty {
            MidgarLog.info("Favorites hearth: \(caught.map(\.login).joined(separator: ", ")) caught fire", category: .ui)
            onIgnite?(caught)
        }
    }

    /// Lights `id` again where it stands, for a capture of the moment a favorite goes live.
    func ignite(_ id: String) {
        scene?.ignite(id)
    }

    private func updateLook() {
        guard let scene else { return }
        let accent = Self.components(Theme.accent.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
        let scale = window?.screen.scale ?? max(traitCollection.displayScale, 1)
        scene.setLook(HearthLook(
            rise: Double(rise),
            left: Double(sides.left),
            scale: Double(scale),
            isLight: traitCollection.userInterfaceStyle == .light,
            accent: accent,
            reducedMotion: UIAccessibility.isReduceMotionEnabled,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        ))
    }

    private func motionOrPowerChanged() {
        updateLook()
        refreshHoldUnderReducedMotion()
    }

    private func updateHolding() {
        guard let stage else { return }
        if isOutOfSight {
            settleHold?.cancel()
            stage.setHolding(true)
        } else {
            stage.setHolding(false)
            refreshHoldUnderReducedMotion()
        }
    }

    /// Under Reduce Motion the hearth is one settled picture: it draws for a moment after anything changes, then holds.
    private func refreshHoldUnderReducedMotion() {
        guard let stage, !isOutOfSight else { return }
        settleHold?.cancel()
        guard UIAccessibility.isReduceMotionEnabled else {
            stage.setHolding(false)
            return
        }
        stage.setHolding(false)
        settleHold = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self, UIAccessibility.isReduceMotionEnabled else { return }
            self.stage?.setHolding(true)
        }
    }

    private func loadPicture(for entry: HearthEntry) {
        guard let artwork, let scene else { return }
        let key = entry.avatarURL?.absoluteString ?? "letter:" + entry.name
        guard pictureKeys[entry.id] != key else { return }
        pictureKeys[entry.id] = key
        pictureTasks[entry.id]?.cancel()
        let id = entry.id
        let name = entry.name
        let seed = entry.member.seed
        let url = entry.avatarURL
        let images = images
        pictureTasks[id] = Task { [weak self] in
            let image: UIImage?
            if let url {
                image = await images.avatarImage(for: url, side: 64, scale: 3)
            } else {
                image = nil
            }
            guard !Task.isCancelled else { return }
            self?.pictureImages[id] = image
            let texture = await artwork.picture(from: image, name: name, seed: seed)
            guard !Task.isCancelled, let texture else { return }
            scene.setPicture(texture, for: id)
            self?.refreshHoldUnderReducedMotion()
            self?.pictureTasks[id] = nil
        }
    }

    /// Each live channel's label is as wide as the room beside its disc; it is drawn again only when its words or
    /// that width change.
    private func rebuildLabelsIfNeeded() {
        guard let artwork, let scene, bounds.width > 1 else { return }
        let scale = window?.screen.scale ?? max(traitCollection.displayScale, 1)
        let radii = scene.placeRadii
        for id in order {
            guard let entry = entries[id], let radius = radii[id] else { continue }
            let detail = entry.stream.map(Self.detail(for:))
            let width = min(max(((2 * radius + 10) / 8).rounded(.down), 8) * 8, 160)
            let key = "\(entry.name)|\(detail ?? "")|\(Int(width))|\(scale)"
            guard labelKeys[id] != key else { continue }
            labelKeys[id] = key
            artwork.label(name: entry.name, detail: detail, width: width, scale: scale) { art in
                scene.setLabel(art, for: id)
            }
        }
    }

    private static func detail(for stream: LiveStream) -> String {
        let viewers = ViewerFormat.string(stream.viewerCount)
        guard !stream.gameName.isEmpty else { return viewers }
        return "\(viewers) · \(stream.gameName)"
    }

    private static func components(_ color: UIColor) -> SIMD3<Float> {
        var red: CGFloat = 0.569
        var green: CGFloat = 0.275
        var blue: CGFloat = 1
        var alpha: CGFloat = 1
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return SIMD3(Float(red), Float(green), Float(blue))
    }

    fileprivate func entry(at point: CGPoint) -> HearthEntry? {
        guard let body = scene?.body(at: SIMD2(Double(point.x), Double(point.y))) else { return nil }
        return entries[body.id]
    }

    fileprivate func frame(of id: String) -> CGRect? {
        guard let body = scene?.bodies.first(where: { $0.id == id }) else { return nil }
        let radius = CGFloat(body.radius)
        return CGRect(x: CGFloat(body.position.x) - radius, y: CGFloat(body.position.y) - radius, width: radius * 2, height: radius * 2)
    }

    override var accessibilityElements: [Any]? {
        get { makeAccessibilityElements() }
        set {}
    }

    private func makeAccessibilityElements() -> [Any] {
        guard let scene else { return [] }
        let bodies = scene.bodies.filter { $0.isShown }
        return bodies
            .sorted { lhs, rhs in
                if lhs.isLive != rhs.isLive { return lhs.isLive }
                if abs(lhs.position.y - rhs.position.y) > 8 { return lhs.position.y < rhs.position.y }
                return lhs.position.x < rhs.position.x
            }
            .compactMap { body -> UIAccessibilityElement? in
                guard let entry = entries[body.id] else { return nil }
                let element = HearthAccessibilityElement(accessibilityContainer: self)
                element.entry = entry
                element.open = { [weak self] in self?.onOpen?(entry) }
                element.accessibilityLabel = Self.spoken(entry)
                element.accessibilityCustomActions = [
                    UIAccessibilityCustomAction(name: String(localized: "Play a Sound"), image: UIImage(systemName: "speaker.wave.2")) { [weak self] _ in
                        self?.sound(entry)
                        return true
                    }
                ]
                element.accessibilityTraits = .button
                let radius = CGFloat(body.radius)
                let frame = CGRect(x: CGFloat(body.position.x) - radius, y: CGFloat(body.position.y) - radius, width: radius * 2, height: radius * 2)
                element.accessibilityFrameInContainerSpace = frame
                return element
            }
    }

    private static func spoken(_ entry: HearthEntry) -> String {
        guard let stream = entry.stream else { return String(localized: "\(entry.name), offline") }
        let viewers = String(localized: "\(stream.viewerCount) viewers")
        guard !stream.gameName.isEmpty else { return String(localized: "\(entry.name), live, \(viewers)") }
        return String(localized: "\(entry.name), live, \(viewers), \(stream.gameName)")
    }
}

/// One favorite read out by VoiceOver; activating it opens the channel.
private final class HearthAccessibilityElement: UIAccessibilityElement {
    var entry: HearthEntry?
    var open: (() -> Void)?

    override func accessibilityActivate() -> Bool {
        open?()
        return open != nil
    }
}

extension HearthView: UIGestureRecognizerDelegate {
    private func setUpGestures() {
        let tracker = HearthTouchTracker { [weak self] phase, point, time in
            self?.track(phase, at: point, time: time)
        }
        tracker.delegate = self
        addGestureRecognizer(tracker)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
        grab.maximumNumberOfTouches = 1
        grab.addTarget(self, action: #selector(grabbed(_:)))
        grab.delegate = self
        addGestureRecognizer(grab)
        addInteraction(UIContextMenuInteraction(delegate: self))
        let drag = UIDragInteraction(delegate: self)
        addInteraction(drag)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === grab || other === grab else { return true }
        return gestureRecognizer is HearthTouchTracker || other is HearthTouchTracker
    }

    /// A drag that starts on a favorite within a moment of the finger landing picks it up; one that starts in the
    /// fire's empty air, or after the finger rested long enough for the menu, leaves the page to scroll.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === grab else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        guard CACurrentMediaTime() - touchedAt < Self.grabWindow else { return false }
        let start = grabStart()
        return entry(at: start) != nil
    }

    /// The page's scrolling and the sidebar's swipe wait for a grab to fail, so a favorite picked up moves alone.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === grab && other is UIPanGestureRecognizer && other.view !== self
    }

    /// Seconds after landing on a favorite that a drag still picks it up; a finger that rests longer is asking for the
    /// menu (or, on iPad, to drag the channel out).
    private static let grabWindow = 0.4

    private func grabStart() -> CGPoint {
        let location = grab.location(in: self)
        let moved = grab.translation(in: self)
        return CGPoint(x: location.x - moved.x, y: location.y - moved.y)
    }

    @objc private func grabbed(_ recognizer: UIPanGestureRecognizer) {
        let point = recognizer.location(in: self)
        let velocity = recognizer.velocity(in: self)
        switch recognizer.state {
        case .began:
            let start = grabStart()
            guard let entry = entry(at: start), scene?.grab(entry.id, at: SIMD2(Double(start.x), Double(start.y))) == true else {
                recognizer.state = .failed
                return
            }
            grabbing = entry.id
            scene?.touch(at: nil, velocity: .zero)
            scene?.drag(to: SIMD2(Double(point.x), Double(point.y)), velocity: SIMD2(Double(velocity.x), Double(velocity.y)))
            Haptics.impact(.light)
            soundboard.play(entry.id, name: entry.name)
        case .changed:
            scene?.drag(to: SIMD2(Double(point.x), Double(point.y)), velocity: SIMD2(Double(velocity.x), Double(velocity.y)))
        case .ended:
            grabbing = nil
            scene?.release(throwing: SIMD2(Double(velocity.x), Double(velocity.y)))
        default:
            grabbing = nil
            scene?.release(throwing: .zero)
        }
    }

    /// Makes `entry` hop and say something.
    private func sound(_ entry: HearthEntry) {
        scene?.poke(entry.id)
        soundboard.play(entry.id, name: entry.name)
    }

    private func track(_ phase: HearthTouchTracker.Phase, at point: CGPoint, time: TimeInterval) {
        if phase == .began { touchedAt = time }
        guard grabbing == nil else {
            if phase == .ended {
                lastTouch = nil
                pressed = nil
                scene?.press(nil)
            }
            return
        }
        switch phase {
        case .began:
            lastTouch = (point, time)
            scene?.touch(at: SIMD2(Double(point.x), Double(point.y)), velocity: .zero)
            pressed = entry(at: point)?.id
            scene?.press(pressed)
            if let pressed { soundboard.warm(pressed) }
        case .moved:
            var velocity = SIMD2<Double>.zero
            if let last = lastTouch, time > last.time {
                let elapsed = time - last.time
                velocity = SIMD2(Double((point.x - last.point.x) / elapsed), Double((point.y - last.point.y) / elapsed))
            }
            lastTouch = (point, time)
            scene?.touch(at: SIMD2(Double(point.x), Double(point.y)), velocity: velocity)
            if let pressed, entry(at: point)?.id != pressed {
                self.pressed = nil
                scene?.press(nil)
            }
        case .ended:
            lastTouch = nil
            scene?.touch(at: nil, velocity: .zero)
            pressed = nil
            scene?.press(nil)
        }
    }

    #if DEBUG
    /// Logs what VoiceOver reads in the hearth, in its order, so a device run can check it without a hand on the device.
    func logReading() {
        let labels = (accessibilityElements ?? []).compactMap { ($0 as? UIAccessibilityElement)?.accessibilityLabel }
        MidgarLog.info("Favorites hearth reads: \(labels.joined(separator: " | "))", category: .ui)
    }

    /// A finger drawn through the fire for `seconds`: a figure of eight across the middle, then lifted, so a device
    /// run can measure the hearth while it is stirred without a hand on the device.
    func rehearseStir(seconds: Double) {
        let size = bounds.size
        MidgarLog.info("Favorites hearth stirred for \(seconds) s", category: .ui)
        Task { @MainActor [weak self] in
            let began = CACurrentMediaTime()
            var phase = HearthTouchTracker.Phase.began
            while true {
                guard let self else { return }
                let elapsed = CACurrentMediaTime() - began
                guard elapsed < seconds else {
                    self.track(.ended, at: .zero, time: CACurrentMediaTime())
                    return
                }
                let turn = elapsed / 1.6 * 2 * Double.pi
                let point = CGPoint(x: size.width * (0.5 + 0.36 * sin(turn)), y: size.height * (0.55 + 0.2 * sin(2 * turn)))
                self.track(phase, at: point, time: CACurrentMediaTime())
                phase = .moved
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }
    /// Pokes up to `count` favorites 1.6 s apart, the live ones first, so a device run hears the soundboard and reads
    /// in the log which bite each played.
    func rehearsePlay(count: Int) {
        let ids = (scene?.bodies ?? []).filter(\.isShown).sorted { $0.isLive && !$1.isLive }.prefix(count).map(\.id)
        MidgarLog.info("Favorites hearth plays \(ids.count) favorites", category: .ui)
        for (index, id) in ids.enumerated() {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.6 * Double(index)))
                guard let self, let entry = self.entries[id] else { return }
                self.sound(entry)
            }
        }
    }

    /// Picks up the coal nearest the middle, swings it up and to the left for a quarter of a second and lets go fast,
    /// then logs how high it flew, where it landed and whether the pile came to rest, and ends the stage's stretch so
    /// its frame count is logged too.
    func rehearseThrow() {
        guard let scene, let coal = scene.bodies.filter({ !$0.isLive && $0.isShown }).min(by: { abs($0.position.x - Double(bounds.midX)) < abs($1.position.x - Double(bounds.midX)) }) else {
            MidgarLog.info("Favorites hearth throw: no coal to throw", category: .ui)
            return
        }
        let start = coal.position
        let velocity = SIMD2(-1_800.0, -2_400.0)
        scene.grab(coal.id, at: start)
        if let entry = entries[coal.id] { soundboard.play(entry.id, name: entry.name) }
        Task { @MainActor [weak self] in
            let began = CACurrentMediaTime()
            var highest = start.y
            while CACurrentMediaTime() - began < 0.25 {
                let elapsed = CACurrentMediaTime() - began
                scene.drag(to: start + velocity * elapsed * 0.4, velocity: velocity)
                try? await Task.sleep(for: .milliseconds(8))
            }
            scene.release(throwing: velocity)
            let thrown = CACurrentMediaTime()
            while CACurrentMediaTime() - thrown < 5 {
                if let body = scene.bodies.first(where: { $0.id == coal.id }) { highest = min(highest, body.position.y) }
                try? await Task.sleep(for: .milliseconds(8))
            }
            let bodies = scene.bodies
            let landed = bodies.first { $0.id == coal.id }
            let coals = bodies.filter { !$0.isLive }
            let fastest = coals.map { ($0.velocity * $0.velocity).sum().squareRoot() }.max() ?? 0
            let still = coals.filter { ($0.velocity * $0.velocity).sum().squareRoot() < 1 }.count
            MidgarLog.info(
                "Favorites hearth throw: flew to y \(Int(highest)) from \(Int(start.y)), landed at \(landed.map { "\(Int($0.position.x)),\(Int($0.position.y))" } ?? "-"), "
                    + "\(still) of \(coals.count) coals still, fastest \(String(format: "%.1f", fastest)) pt/s",
                category: .ui
            )
            guard let self else { return }
            self.isOutOfSight = true
            try? await Task.sleep(for: .milliseconds(300))
            self.isOutOfSight = false
        }
    }
    #endif

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard let entry = entry(at: recognizer.location(in: self)) else { return }
        Haptics.impact(.light)
        sound(entry)
    }
}

extension HearthView: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let entry = entry(at: location), let made = menu?(entry) else { return nil }
        return UIContextMenuConfiguration(identifier: entry.id as NSString, previewProvider: nil) { _ in made }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        guard let id = identifier as? String else { return nil }
        return preview(of: id)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        guard let id = identifier as? String else { return nil }
        return preview(of: id)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        guard let animator else {
            putBackLifted()
            return
        }
        animator.addCompletion { [weak self] in
            self?.putBackLifted()
        }
    }

    /// Puts the lifted favorite back into the fire once its picture has landed where the orb stands.
    fileprivate func putBackLifted() {
        scene?.lift(nil)
        refreshHoldUnderReducedMotion()
    }

    /// The favorite lifted out of the fire as its own disc, the size the fire draws it, while the fire leaves it out:
    /// the Metal layer itself cannot be lifted, and UIKit moves the lifted picture to make room for the menu, so an
    /// orb left behind would show beside it. The disc is in no window until UIKit places it at the orb. A hearth that
    /// has left its window (an action that switched rooms) gives none, since UIKit aborts on a target outside a window.
    fileprivate func preview(of id: String) -> UITargetedPreview? {
        guard window != nil, let body = scene?.bodies.first(where: { $0.id == id }), let entry = entries[id] else { return nil }
        let radius = CGFloat(body.radius * (0.55 + 0.45 * body.presence))
        let center = CGPoint(x: body.position.x, y: body.position.y)
        let disc = UIImageView(frame: CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2))
        disc.contentMode = .scaleAspectFill
        disc.clipsToBounds = true
        disc.layer.cornerRadius = radius
        disc.backgroundColor = Theme.surfaceElevated
        disc.image = pictureImages[id] ?? HearthArtwork.letterImage(of: entry.name, seed: entry.member.seed, side: radius * 2, scale: traitCollection.displayScale)
        scene?.lift(id)
        refreshHoldUnderReducedMotion()
        let parameters = UIPreviewParameters()
        parameters.visiblePath = UIBezierPath(ovalIn: disc.bounds)
        parameters.backgroundColor = .clear
        return UITargetedPreview(view: disc, parameters: parameters, target: UIPreviewTarget(container: self, center: center))
    }
}

extension HearthView: UIDragInteractionDelegate {
    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem] {
        guard let entry = entry(at: session.location(in: self)) else { return [] }
        let items = dragItems?(entry) ?? []
        items.forEach { $0.localObject = entry.id }
        return items
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: any UIDragSession) -> UITargetedDragPreview? {
        guard let id = item.localObject as? String, let preview = preview(of: id) else { return nil }
        return UITargetedDragPreview(view: preview.view, parameters: preview.parameters, target: preview.target)
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: any UIDragSession, didEndWith operation: UIDropOperation) {
        putBackLifted()
    }
}

/// Follows every finger on the hearth without ever claiming it, so the page still scrolls under a drag while the fire
/// is stirred by it.
private final class HearthTouchTracker: UIGestureRecognizer {
    enum Phase {
        case began
        case moved
        case ended
    }

    private let report: (Phase, CGPoint, TimeInterval) -> Void
    private weak var tracked: UITouch?

    init(report: @escaping (Phase, CGPoint, TimeInterval) -> Void) {
        self.report = report
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, let touch = touches.first, let view else { return }
        tracked = touch
        report(.began, touch.location(in: view), touch.timestamp)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked), let view else { return }
        report(.moved, tracked.location(in: view), tracked.timestamp)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(touches)
    }

    private func finish(_ touches: Set<UITouch>) {
        guard let tracked, touches.contains(tracked), let view else { return }
        report(.ended, tracked.location(in: view), tracked.timestamp)
        self.tracked = nil
        state = .failed
    }

    override func reset() {
        super.reset()
        if tracked != nil { report(.ended, .zero, CACurrentMediaTime()) }
        tracked = nil
    }
}
