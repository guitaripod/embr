import UIKit

#if os(iOS)
import CoreHaptics
import MidgarCore
/// Haptics through generators kept for the life of the app and prepared again after each use, so a tap, a send or a
/// swipe crossing its threshold is felt the moment it happens rather than after the Taptic Engine wakes.
@MainActor
enum Haptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    private static var impactGenerators: [UIImpactFeedbackGenerator.FeedbackStyle: UIImpactFeedbackGenerator] = [:]
    private static var gateEngine: CHHapticEngine?
    private static var gateOpenPlayer: (any CHHapticPatternPlayer)?
    private static var gateClosePlayer: (any CHHapticPatternPlayer)?
    private static var gateSettlePlayer: (any CHHapticPatternPlayer)?

    static func selection(_ store: SettingsStore = .shared) {
        guard store.current.hapticsEnabled else { return }
        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light, store: SettingsStore = .shared) {
        guard store.current.hapticsEnabled else { return }
        let generator = impactGenerator(style)
        generator.impactOccurred()
        generator.prepare()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType, store: SettingsStore = .shared) {
        guard store.current.hapticsEnabled else { return }
        notificationGenerator.notificationOccurred(type)
        notificationGenerator.prepare()
    }

    /// Wakes the engine for an impact that is about to happen, as when a drag starts toward a threshold.
    static func prepareImpact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        impactGenerator(style).prepare()
    }

    /// Builds the gate's Core Haptics engine once and wakes it, so the first tap of the seam is felt immediately. The
    /// engine shuts the hardware down by itself once it has been idle, a reset by the system builds it again, and every
    /// play wakes it first.
    static func prepareClipGate() {
        if let gateEngine {
            try? gateEngine.start()
            return
        }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = true
            engine.stoppedHandler = { @Sendable reason in
                MidgarLog.info("clip gate haptics stopped: \(reason.rawValue)", category: .ui)
            }
            engine.resetHandler = { @Sendable in
                Task { @MainActor in rebuildClipGate() }
            }
            try engine.start()
            gateOpenPlayer = try engine.makePlayer(with: gateOpenPattern())
            gateClosePlayer = try engine.makePlayer(with: gateClosePattern())
            gateSettlePlayer = try engine.makePlayer(with: gateSettlePattern())
            gateEngine = engine
            MidgarLog.info("clip gate haptics ready", category: .ui)
        } catch {
            gateEngine = nil
            gateOpenPlayer = nil
            gateClosePlayer = nil
            gateSettlePlayer = nil
            MidgarLog.notice("clip gate haptics unavailable: \(error)", category: .ui)
        }
    }

    /// Throws away the engine and its players after the system reset the haptic server, which leaves both unusable,
    /// and builds them again.
    private static func rebuildClipGate() {
        MidgarLog.notice("clip gate haptics reset by the system", category: .ui)
        gateEngine = nil
        gateOpenPlayer = nil
        gateClosePlayer = nil
        gateSettlePlayer = nil
        prepareClipGate()
    }

    /// The seam's first bite: a sharp shutter tick with a short mechanical tail.
    static func clipGateOpen(store: SettingsStore = .shared) {
        guard store.current.hapticsEnabled else { return }
        if playGate(gateOpenPlayer) { return }
        impact(.light, store: store)
    }

    /// The gate lands open: a single soft tick under the first frame of video.
    static func clipGateSettled(store: SettingsStore = .shared) {
        guard store.current.hapticsEnabled else { return }
        _ = playGate(gateSettlePlayer)
    }

    /// The gate closes: two low, dull taps a few milliseconds apart.
    static func clipGateClose(store: SettingsStore = .shared) {
        guard store.current.hapticsEnabled else { return }
        if playGate(gateClosePlayer) { return }
        impact(.soft, store: store)
    }

    private static func playGate(_ player: (any CHHapticPatternPlayer)?) -> Bool {
        if gateEngine == nil { prepareClipGate() }
        guard let engine = gateEngine, let player else { return false }
        try? engine.start()
        do {
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            return false
        }
    }

    private static func gateOpenPattern() throws -> CHHapticPattern {
        let tick = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.62),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.92),
            ],
            relativeTime: 0
        )
        let tail = CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.16),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
            ],
            relativeTime: 0.004,
            duration: 0.04
        )
        let fade = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
                .init(relativeTime: 0, value: 1),
                .init(relativeTime: 0.04, value: 0),
            ],
            relativeTime: 0
        )
        return try CHHapticPattern(events: [tick, tail], parameterCurves: [fade])
    }

    private static func gateClosePattern() throws -> CHHapticPattern {
        let first = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.5),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.28),
            ],
            relativeTime: 0
        )
        let second = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.3),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.2),
            ],
            relativeTime: 0.008
        )
        return try CHHapticPattern(events: [first, second], parameters: [])
    }

    private static func gateSettlePattern() throws -> CHHapticPattern {
        let tick = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.3),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.36),
            ],
            relativeTime: 0
        )
        return try CHHapticPattern(events: [tick], parameters: [])
    }

    private static func impactGenerator(_ style: UIImpactFeedbackGenerator.FeedbackStyle) -> UIImpactFeedbackGenerator {
        if let generator = impactGenerators[style] { return generator }
        let generator = UIImpactFeedbackGenerator(style: style)
        impactGenerators[style] = generator
        return generator
    }
}
#endif
