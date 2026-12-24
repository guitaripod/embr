import Foundation

extension Date.FormatStyle {
    /// For a date that heads a list or stands alone on its line: with the capital letter a line begins with, also in the
    /// languages that write their weekdays small.
    var atLineStart: Date.FormatStyle {
        var style = self
        style.capitalizationContext = .beginningOfSentence
        return style
    }
}
