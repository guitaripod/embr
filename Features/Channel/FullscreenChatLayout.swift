import UIKit

/// How a full-screen stream and its chat share the window. Two of them divide the window between
/// the two — the picture keeps its whole frame and chat gets a page of its own — and three let the
/// picture keep the window while chat takes a rail, a card's corner or a single line.
nonisolated enum FullscreenChatLayout: String, CaseIterable, Codable, Sendable {
    /// The window divided along its long side: chat a full-height column beside the picture, or a
    /// band under it when the window is taller than it is wide.
    case page
    /// Chat in a band along the bottom edge, the picture above it as large as the window allows.
    case band
    /// Chat floating in a card over the picture, which fills the window behind it.
    case glass
    /// Chat filling the window, the picture floating in a card over it.
    case focus
    /// The picture alone with one line of chat along its bottom edge.
    case ticker

    var title: String {
        switch self {
        case .page: String(localized: "Beside")
        case .band: String(localized: "Below")
        case .glass: String(localized: "Overlay")
        case .focus: String(localized: "Chat First")
        case .ticker: String(localized: "Ticker")
        }
    }

    var symbol: String {
        switch self {
        case .page: "rectangle.split.2x1"
        case .band: "rectangle.split.1x2"
        case .glass: "rectangle.on.rectangle"
        case .focus: "pip"
        case .ticker: "text.bubble"
        }
    }

    /// The next layout in the order the control steps through.
    var next: FullscreenChatLayout {
        stepped(by: 1)
    }

    /// The layout `offset` places along the order the control steps through, wrapping at either end.
    func stepped(by offset: Int) -> FullscreenChatLayout {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[((index + offset) % all.count + all.count) % all.count]
    }

    /// The layout a window gets before the viewer picks one: a window with an iPad's room gives
    /// chat a band under the picture when there is width to spend, a page of its own when the
    /// window is taller than it is wide, and a phone-shaped one floats chat over the picture as it
    /// always has.
    @MainActor
    static func automatic(for size: CGSize) -> FullscreenChatLayout {
        guard OrientationCoordinator.usesTabletLayout(for: size) else { return .glass }
        return size.width > size.height ? .band : .page
    }

    /// Whether the layout keeps chat clear of the system's bars, so the two panes take the safe
    /// area; the three that fill the window run edge to edge.
    var dividesTheWindow: Bool {
        self == .page || self == .band
    }

    /// A chat column's width beside the picture, within bounds that leave the picture usable and
    /// shrink with a window too narrow to give chat a full phone's width. Left to itself it takes a
    /// little over a third of a phone's window, and a tablet's gives the room beyond that to the picture.
    static func columnWidth(_ preferred: CGFloat, windowWidth: CGFloat, smallest: Bool = false) -> CGFloat {
        let least = min(300, windowWidth * 0.42)
        guard !smallest else { return least }
        let maximum = max(least, min(620, windowWidth - max(220, windowWidth * 0.3)))
        let target = preferred > 0 ? preferred : max(min(windowWidth * 0.36, 344), windowWidth * 0.28)
        return min(maximum, max(least, target))
    }

    /// The chat band's height under the picture.
    static func bandHeight(for windowHeight: CGFloat) -> CGFloat {
        min(430, max(190, windowHeight * 0.34))
    }
}

/// What a full-screen chat stage was built for, so a layout pass that changes none of it leaves the
/// stage alone: the fold's place, the window's size and which chat is showing all decide it.
nonisolated struct FullscreenChatStage: Equatable, Sendable {
    let layout: FullscreenChatLayout
    let hidesChat: Bool
    let composing: Bool
    let backdrop: OverlayChatBackdrop
    let showsComposer: Bool
    let edge: OverlayChatEdge
    let overlaySize: OverlayChatSize
    let overlayWidth: CGFloat
    let fold: FoldRegion?
    let size: CGSize
    let chat: ObjectIdentifier
}
