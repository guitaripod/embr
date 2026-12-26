import EmbrCore
import MidgarCore
import MidgarStage
import UIKit

/// The chat beam on screen: a strip of the shared Metal stage along the foot of a chat, clear wherever the beam is not,
/// so the chat's page shows through and the messages read over its glow. It draws 60 frames a second while it moves,
/// 30 in Low Power Mode, and one still frame under Reduce Motion.
final class ChatBeamView: UIView {
    private var stage: MidgarStageView?
    private var scene: ChatBeamScene?
    private var shown: ChatBeam?
    private var accent: UIColor = Theme.accent
    private var stillHold: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var isBuilding = false
    private var isResting = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isAccessibilityElement = false
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyMotion() }
            },
            center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyMotion() }
            },
        ]
        registerForTraitChanges([UITraitUserInterfaceStyle.self, RoomAccentTrait.self]) { (self: Self, _: UITraitCollection) in
            self.applyLook()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Shows `beam`, or takes the beam away for nil. `accent` colors a beam that follows the app's accent.
    func show(_ beam: ChatBeam?, accent: UIColor = Theme.accent) {
        self.accent = accent
        guard let beam else {
            shown = nil
            tearDown()
            return
        }
        let first = shown == nil
        shown = beam
        if stage == nil { build() }
        applyLook()
        if first { MidgarLog.info("chat beam on: \(beam.template ?? beam.form.rawValue)", category: .chat) }
    }

    /// Rests the beam while the composer stands over the foot: it keeps drawing as the keyboard rises over it, then
    /// holds its last frame behind the keyboard, so it is already there and moving the moment the keyboard goes.
    func rest(_ resting: Bool) {
        guard resting != isResting else { return }
        isResting = resting
        refreshStillFrame()
    }

    /// Lifts the beam for messages that just reached the chat.
    func note(messages count: Int) {
        scene?.note(messages: count)
    }

    /// Runs a sweep along the beam for a sub, cheer or raid.
    func surge() {
        scene?.surge()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stage?.frame = bounds
        let scale = window?.screen.scale ?? traitCollection.displayScale
        scene?.setGeometry(widthInPoints: Double(bounds.width), scale: Double(max(scale, 1)))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
        if window != nil { applyMotion() }
    }

    /// Builds the stage once the pipeline is ready, which is built off the main thread, so a channel opened before
    /// launch has finished preparing it never waits on the compile.
    private func build() {
        guard !isBuilding else { return }
        isBuilding = true
        Task { [weak self] in
            let parts = await ChatBeamRenderer.parts()
            guard let self else { return }
            self.isBuilding = false
            guard let parts, self.shown != nil, self.stage == nil else { return }
            self.makeStage(parts: parts)
        }
    }

    private func makeStage(parts: ChatBeamRenderer.Parts) {
        let scene = ChatBeamScene(parts: parts, look: currentLook(), still: Self.isStill, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        let stage = MidgarStageView(label: "Chat beam", pixelFormat: ChatBeamRenderer.pixelFormat, isOpaque: false) { _, _ in scene }
        guard stage.isRunning else { return }
        stage.frame = bounds
        addSubview(stage)
        self.stage = stage
        self.scene = scene
        setNeedsLayout()
        layoutIfNeeded()
        applyMotion()
    }

    private func tearDown() {
        stillHold?.cancel()
        stage?.removeFromSuperview()
        stage = nil
        scene = nil
    }

    private func applyLook() {
        guard scene != nil else { return }
        scene?.setLook(currentLook())
        refreshStillFrame()
    }

    private func currentLook() -> ChatBeamScene.Look {
        let beam = shown ?? .standard
        let dark = traitCollection.userInterfaceStyle == .dark
        let colors = beam.shaderColors(accent: ChatStyle.Ink(accent, traits: traitCollection)).map { ink in
            SIMD3<Float>(Float(ink.red), Float(ink.green), Float(ink.blue))
        }
        return ChatBeamScene.Look(beam: beam, colors: colors, dark: dark)
    }

    private static var isStill: Bool { UIAccessibility.isReduceMotionEnabled }

    private func applyMotion() {
        scene?.setStill(Self.isStill, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        refreshStillFrame()
    }

    /// Under Reduce Motion the beam is one picture, and a resting beam waits behind the keyboard: frames run just long
    /// enough to draw the new look or for the keyboard to cover the beam, then hold.
    private func refreshStillFrame() {
        stillHold?.cancel()
        guard let stage else { return }
        stage.setHolding(false)
        guard Self.isStill || isResting else { return }
        let hold = DispatchWorkItem { [weak stage] in stage?.setHolding(true) }
        stillHold = hold
        DispatchQueue.main.asyncAfter(deadline: .now() + (isResting ? 0.6 : 0.25), execute: hold)
    }
}
