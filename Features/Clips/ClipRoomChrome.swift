import EmbrCore
import UIKit

/// The chrome a clip feed wears when it is a room rather than a sheet opened from a channel: the
/// close button becomes a control for what the tape is ordered by, and a line under the title says
/// what is new since the viewer last looked.
struct ClipRoomChrome {
    let mode: ClipFeedMode
    let freshness: String?
    let onMode: (ClipFeedMode) -> Void
    /// What the feed offers when the tape runs out. This is the one screen the platforms that ship
    /// endless feeds cannot have, so it says the feed is over and offers a way back in.
    let trailer: ClipFeedTrailer?
}

struct ClipFeedTrailer {
    let title: String
    let message: String
    let actions: [(title: String, handler: () -> Void)]
}

extension ClipFeedMode {
    var title: String {
        switch self {
        case .fresh: return String(localized: "Fresh", comment: "Clip feed order: what is new since the last visit")
        case .top: return String(localized: "Top", comment: "Clip feed order: the most viewed this week")
        case .catchUp: return String(localized: "Catch up", comment: "Clip feed order: the oldest unseen clips")
        }
    }

    var symbol: String {
        switch self {
        case .fresh: return "sparkles"
        case .top: return "chart.line.uptrend.xyaxis"
        case .catchUp: return "clock.arrow.circlepath"
        }
    }

    var explanation: String {
        switch self {
        case .fresh: return String(localized: "New since you last looked", comment: "Clip feed order explanation")
        case .top: return String(localized: "Most watched this week", comment: "Clip feed order explanation")
        case .catchUp: return String(localized: "Oldest you have not seen", comment: "Clip feed order explanation")
        }
    }
}
