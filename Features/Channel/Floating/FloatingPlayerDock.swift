import CoreGraphics

/// Where the floating player stands in its window: on the tab bar, whose shape it goes on upward, or by itself in the
/// corner of a window whose rooms stand at the top or down a side.
nonisolated struct FloatingPlayerDock: Equatable, Sendable {
    /// How far the player's sides and foot are from the window's.
    var left: CGFloat = 0
    var right: CGFloat = 0
    var bottom: CGFloat = 0
    var width: CGFloat = 0
    /// The part of the player that lies behind the bar; none where it stands by itself.
    var base: CGFloat = 0
    var radius: CGFloat = 0
    /// Whether the bar runs from edge to edge, as before Liquid Glass.
    var isFlush = false
    /// The room between the top of the bar and the page's own top.
    var room: CGFloat = 0
    /// Whether the page in front leaves the player more than a line.
    var allowsOpen = true

    func canOpen(_ shape: FloatingPlayerShape) -> Bool {
        allowsOpen && room - shape.open >= FloatingPlayerShape.roomAbove
    }

    /// The player with as many lines of chat as are wished for, or as many of them as leave it room to open.
    func fitting(_ lines: Int, shape: (Int) -> FloatingPlayerShape) -> FloatingPlayerShape {
        for count in stride(from: lines, to: 0, by: -1) {
            let fitted = shape(count)
            if canOpen(fitted) { return fitted }
        }
        return shape(lines)
    }
}
