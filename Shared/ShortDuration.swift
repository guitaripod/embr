import Foundation

/// How long something lasts, in the shortest words the viewer's language has for it. Traditional Chinese's shortest
/// form reads as a time of day ("2時5分"), so it gets the next longer one.
enum ShortDuration {
    static func text(_ seconds: TimeInterval, in units: NSCalendar.Unit, most: Int = 0, locale: Locale = .autoupdatingCurrent) -> String? {
        var calendar = Calendar.autoupdatingCurrent
        calendar.locale = locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.allowedUnits = units
        formatter.maximumUnitCount = most
        formatter.unitsStyle = locale.language.script == .hanTraditional ? .brief : .abbreviated
        return formatter.string(from: seconds)?.holdingNumbers
    }
}
