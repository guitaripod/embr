import EmbrCore
import UIKit

/// The chrome a clip feed wears when it is a room rather than a sheet opened from a channel: the
/// close button becomes a control for what the tape is ordered by, and a line under the title says
/// what is new since the viewer last looked.
struct ClipRoomChrome {
    let mode: ClipFeedMode
    let freshness: String?
    let onMode: (ClipFeedMode) -> Void
    /// Leaves the room for the one the viewer came from, since the tape hides the tab bar.
    let onExit: () -> Void
    /// What the feed offers when the tape runs out. This is the one screen the platforms that ship
    /// endless feeds cannot have, so it says the feed is over and offers a way back in.
    let trailer: ClipFeedTrailer?
}

/// A clip's channel as the room knows it from the follow list: enough to open the channel page, and
/// whether it is live right now.
nonisolated struct ClipChannelLink: Sendable, Equatable {
    let id: String
    let login: String
    let name: String
    let isLive: Bool
}

struct ClipFeedTrailer {
    let title: String
    let message: String
    let actions: [(title: String, handler: () -> Void)]
}

extension ClipFeedViewController {
    /// The order control's menu: one action per mode, with the sentence that mode answers.
    func makeModeMenu(_ room: ClipRoomChrome) -> UIMenu {
        UIMenu(title: String(localized: "Order", comment: "Clip feed order menu"), children: ClipFeedMode.allCases.map { mode in
            UIAction(
                title: mode.title,
                subtitle: mode.explanation,
                image: UIImage(systemName: mode.symbol),
                state: mode == room.mode ? .on : .off
            ) { _ in
                room.onMode(mode)
            }
        })
    }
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
