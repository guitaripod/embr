import CoreGraphics

/// How tall the player a viewer left stands over the tab bar, folded to a line or open with its picture and a few lines
/// of chat, and where it comes to rest once a finger lets go of it.
nonisolated struct FloatingPlayerShape: Equatable, Sendable {
    enum Landing: Sendable {
        case closed, folded, open
        /// Pulled up past its open size: the channel's page.
        case channel
    }

    static let side: CGFloat = 10
    static let top: CGFloat = 14
    static let foot: CGFloat = 8
    static let gap: CGFloat = 4
    static let foldedPicture = CGSize(width: 88, height: 49.5)
    /// The least a room keeps of the window above an open player.
    static let roomAbove: CGFloat = 280
    private static let widestPicture: CGFloat = 240
    private static let pullToChannel: CGFloat = 56

    let width: CGFloat
    let chat: CGFloat

    var openPicture: CGSize {
        let width = min(Self.widestPicture, ((width - Self.side * 2) * 0.55).rounded())
        return CGSize(width: width, height: (width * 9 / 16).rounded())
    }

    var folded: CGFloat { Self.top + Self.foldedPicture.height + Self.foot }
    var open: CGFloat { Self.top + openPicture.height + Self.gap + chat + Self.foot }

    /// How far the player is from folded, 0, to open, 1.
    func progress(at height: CGFloat) -> CGFloat {
        guard open > folded else { return 0 }
        return min(1, max(0, (height - folded) / (open - folded)))
    }

    func picture(at height: CGFloat) -> CGSize {
        let progress = progress(at: height)
        let width = Self.foldedPicture.width + (openPicture.width - Self.foldedPicture.width) * progress
        return CGSize(width: width, height: width * 9 / 16)
    }

    /// The height drawn under a finger that would have it `height` tall: its own up to the tallest it may rest at, and
    /// less and less of what is beyond.
    func drawn(_ height: CGFloat, canOpen: Bool) -> CGFloat {
        let tallest = canOpen ? open : folded
        return height <= tallest ? max(0, height) : tallest + (height - tallest) * 0.3
    }

    /// Where a player let go of at `height` comes to rest.
    /// - Parameter velocity: the finger's, in points a second, down being positive.
    func landing(at height: CGFloat, velocity: CGFloat, wasOpen: Bool, canOpen: Bool) -> Landing {
        let thrown = height - velocity * 0.12
        let tallest = canOpen ? open : folded
        if thrown > tallest + Self.pullToChannel { return .channel }
        if canOpen, thrown > (folded + open) / 2 { return .open }
        let mayClose = !wasOpen || height < folded
        return mayClose && thrown < folded / 2 ? .closed : .folded
    }
}
