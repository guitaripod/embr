import Foundation

/// What happens when a clip reaches its end: loop the clip, or move on to the next one in the feed.
nonisolated enum ClipEndBehavior: String, CaseIterable, Sendable {
    case loop
    case next

    var title: String {
        switch self {
        case .loop: String(localized: "Loop Clip", comment: "Clip player setting, when a clip ends")
        case .next: String(localized: "Play Next Clip", comment: "Clip player setting, when a clip ends")
        }
    }
}

/// How long the player keeps its controls up before fading them away while a clip plays.
nonisolated enum ClipControlAutoHide: String, CaseIterable, Sendable {
    case afterFourSeconds
    case afterEightSeconds
    case never

    var delay: TimeInterval? {
        switch self {
        case .afterFourSeconds: 4
        case .afterEightSeconds: 8
        case .never: nil
        }
    }

    var title: String {
        switch self {
        case .afterFourSeconds: String(localized: "After 4 Seconds", comment: "Clip player setting, controls hide after four seconds")
        case .afterEightSeconds: String(localized: "After 8 Seconds", comment: "Clip player setting, controls hide after eight seconds")
        case .never: String(localized: "Never", comment: "Clip player setting, controls stay on screen")
        }
    }
}

enum ClipSpeedText {
    static func title(_ rate: Float) -> String {
        switch rate {
        case 0.5: String(localized: "0.5×", comment: "Clip feed playback speed")
        case 0.75: String(localized: "0.75×", comment: "Clip feed playback speed")
        case 1: String(localized: "1×", comment: "Clip feed playback speed")
        case 1.25: String(localized: "1.25×", comment: "Clip feed playback speed")
        case 1.5: String(localized: "1.5×", comment: "Clip feed playback speed")
        case 1.75: String(localized: "1.75×", comment: "Clip feed playback speed")
        case 3: String(localized: "3×", comment: "Clip feed playback speed")
        default: String(localized: "2×", comment: "Clip feed playback speed")
        }
    }

    static func skip(_ seconds: TimeInterval) -> String {
        switch seconds {
        case 5: String(localized: "5 Seconds", comment: "Clip player setting, double-tap skip distance")
        case 15: String(localized: "15 Seconds", comment: "Clip player setting, double-tap skip distance")
        case 30: String(localized: "30 Seconds", comment: "Clip player setting, double-tap skip distance")
        default: String(localized: "10 Seconds", comment: "Clip player setting, double-tap skip distance")
        }
    }

    static func skipBadge(_ seconds: TimeInterval) -> String {
        "\(Int(seconds.rounded()))"
    }
}
