import UIKit

extension LaidOutMessage {
    /// The tinted card behind a row that stands out, or the bubble a chat style gives every row.
    struct Card {
        let fill: UIColor
        var bar: UIColor?
        var radius = ChatMetrics.cardRadius
    }

    /// Mentions and highlight words stand on the accent with its bar, channel notices on their own color with a bar of it,
    /// cheers, channel-point highlights and messages the streamer read aloud on a plain tint.
    var card: Card? {
        if highlight != nil { return Card(fill: Theme.mentionBackground(on: accent), bar: accent ?? Theme.accent) }
        if let notice { return Card(fill: Theme.noticeCard(notice), bar: Theme.noticeColor(notice)) }
        if isCheer { return Card(fill: Theme.cheerHighlight) }
        if isHighlighted || isAnnouncement || readAloudRange != nil { return Card(fill: Theme.highlightedMessage(on: accent)) }
        return bubble.map { Card(fill: $0, radius: ChatMetrics.bubbleRadius) }
    }

    /// Where the card stands in a row of `size`.
    func cardFrame(in size: CGSize) -> CGRect {
        CGRect(origin: .zero, size: size).insetBy(dx: ChatMetrics.cardInset, dy: bubble == nil ? 1 : 2)
    }

    /// Where the line naming the message a reply answers stands in a row `width` wide.
    func replyFrame(in width: CGFloat) -> CGRect {
        CGRect(x: ChatMetrics.edge, y: rowInset - 2, width: width - ChatMetrics.edge * 2, height: replyHeight)
    }
}
