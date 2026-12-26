import EmbrCore
import MidgarCore
import MidgarStage
import UIKit

/// The stage the chats' capsules play on: one Metal surface behind a row of names, as long as the row itself, so it
/// scrolls with the names it belongs to. It is there only while a capsule has an effect, draws 60 frames a second, 30 in
/// Low Power Mode, and holds one picture under Reduce Motion.
final class ChatCapsuleStageView: UIView {
    /// How far an effect may reach over the row's top and foot.
    static let bleed: CGFloat = 12
    /// The longest row a drawable can hold at three pixels a point.
    private static let longest: CGFloat = 5400

    /// Told once the stage draws, from when on the row's own capsules may step aside.
    var onReady: (() -> Void)?
    private(set) var isPlaying = false

    private var stage: MidgarStageView?
    private var scene: ChatCapsuleScene?
    private var figures: [ChatCapsuleFigure] = []
    private var isBuilding = false
    private var stillHold: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        let names = [UIAccessibility.reduceMotionStatusDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyMotion() }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Shows the given capsules, whose frames are in the row's own coordinates, on a row of `size`.
    func show(_ next: [ChatCapsuleFigure], row size: CGSize) {
        let place = CGRect(x: 0, y: -Self.bleed, width: min(size.width, Self.longest), height: size.height + Self.bleed * 2)
        if frame != place, place.width > 0 { frame = place }
        guard next != figures else { return }
        figures = next
        guard !next.isEmpty else {
            tearDown()
            return
        }
        if stage == nil { build() }
        hand()
        refreshStillFrame()
    }

    func note(messages count: Int, in id: String) {
        scene?.note(messages: count, in: id)
    }

    /// Leaves out the capsules that have scrolled out of sight.
    func setVisible(_ range: ClosedRange<CGFloat>) {
        scene?.setVisible(Double(range.lowerBound) - 40...Double(range.upperBound) + 40)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stage?.frame = bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        hand()
        applyMotion()
    }

    private func hand() {
        let scale = window?.screen.scale ?? traitCollection.displayScale
        scene?.show(figures.map { figure in
            var moved = figure
            moved.frame.origin.y += Self.bleed
            return moved
        }, scale: Double(max(scale, 1)))
    }

    private func build() {
        guard !isBuilding else { return }
        isBuilding = true
        Task { [weak self] in
            let parts = await ChatCapsuleRenderer.parts()
            guard let self else { return }
            self.isBuilding = false
            guard let parts, !self.figures.isEmpty, self.stage == nil else { return }
            self.makeStage(parts)
        }
    }

    private func makeStage(_ parts: ChatCapsuleRenderer.Parts) {
        let scene = ChatCapsuleScene(parts: parts, still: Motion.reduced, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        let stage = MidgarStageView(label: "Chat capsules", pixelFormat: ChatCapsuleRenderer.pixelFormat, isOpaque: false) { _, _ in scene }
        guard stage.isRunning else { return }
        self.scene = scene
        self.stage = stage
        hand()
        stage.frame = bounds
        addSubview(stage)
        applyMotion()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self, weak stage] in
            guard let self, let stage, stage === self.stage else { return }
            self.isPlaying = true
            self.onReady?()
        }
    }

    private func tearDown() {
        stillHold?.cancel()
        stage?.removeFromSuperview()
        stage = nil
        scene = nil
        isPlaying = false
    }

    private func applyMotion() {
        scene?.setStill(Motion.reduced, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        refreshStillFrame()
    }

    /// Under Reduce Motion frames run only long enough to draw the new look.
    private func refreshStillFrame() {
        stillHold?.cancel()
        guard let stage else { return }
        stage.setHolding(false)
        guard Motion.reduced else { return }
        let hold = DispatchWorkItem { [weak stage] in stage?.setHolding(true) }
        stillHold = hold
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: hold)
    }
}
