import UIKit

/// How sharp Auto may play while the device runs hot or saves power: 720p when it is warm or in Low Power Mode and
/// 480p when it is close to throttling, because decoding and drawing 1080p60 is most of what a stream costs in heat and
/// battery. A quality the viewer picked is theirs and is never capped.
nonisolated struct PlaybackHeatCap: Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        case warm
        case hot
        case lowPower
    }

    let maximumResolution: CGSize
    let reason: Reason?

    static let none = PlaybackHeatCap(maximumResolution: .zero, reason: nil)

    static func make(thermal: ProcessInfo.ThermalState, lowPower: Bool) -> PlaybackHeatCap {
        switch thermal {
        case .critical:
            return PlaybackHeatCap(maximumResolution: CGSize(width: 854, height: 480), reason: .hot)
        case .serious:
            return PlaybackHeatCap(maximumResolution: CGSize(width: 1280, height: 720), reason: .warm)
        default:
            return lowPower ? PlaybackHeatCap(maximumResolution: CGSize(width: 1280, height: 720), reason: .lowPower) : .none
        }
    }

    static func current() -> PlaybackHeatCap {
        let process = ProcessInfo.processInfo
        return make(thermal: process.thermalState, lowPower: process.isLowPowerModeEnabled)
    }

    var label: String {
        maximumResolution == .zero ? "none" : "\(Int(maximumResolution.height))p"
    }

    /// What the quality picker says about the cap, or nil without one.
    @MainActor
    var note: String? {
        let device = UIDevice.current.model
        switch reason {
        case .hot: return String(localized: "Auto plays up to 480p while your \(device) cools down.")
        case .warm: return String(localized: "Auto plays up to 720p while your \(device) cools down.")
        case .lowPower: return String(localized: "Auto plays up to 720p in Low Power Mode.")
        case nil: return nil
        }
    }
}
