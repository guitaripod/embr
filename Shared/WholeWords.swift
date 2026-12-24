import UIKit

/// Letters small enough for a narrow place to hold each of its words in one piece.
enum WholeWords {
    /// `full` in the largest size at which every word of `text` fits `room`, and no smaller than `smallest` of its own. A word
    /// is measured in the size it is drawn in, since small letters are set wider apart.
    static func font(_ full: UIFont, for text: String, in room: CGFloat, smallest: CGFloat = 0.6) -> UIFont {
        var fitting = full
        while longest(in: text, font: fitting) > room, fitting.pointSize > full.pointSize * smallest {
            fitting = full.withSize(fitting.pointSize - 0.25)
        }
        return fitting
    }

    /// How wide the longest word of a text is. What a no-break space holds together is one word: a line narrower than that
    /// is broken in the middle of its letters.
    static func longest(in text: String, font: UIFont) -> CGFloat {
        text.split { $0.isWhitespace && $0 != "\u{00A0}" }
            .map { (String($0) as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
            .max() ?? 0
    }
}
