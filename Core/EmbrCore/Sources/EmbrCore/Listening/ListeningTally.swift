import Foundation

/// Counts whether lines are ready before the viewer hears the words. A line's lead is how many seconds before its
/// first word reached the viewer the line was there; a late line has a negative one.
public struct ListeningTally: Sendable, Equatable {
    public private(set) var leads: [Double] = []
    private var translations: [Double] = []

    public init() {}

    public mutating func add(lead: Double) {
        leads.append(lead)
    }

    /// Notes how many seconds one line took to translate.
    public mutating func add(translation seconds: Double) {
        translations.append(seconds)
    }

    public mutating func removeAll() {
        leads = []
        translations = []
    }

    public var count: Int { leads.count }

    /// How many lines were there in time if the picture came `delay` seconds later than it does.
    public func inTime(withDelay delay: Double = 0) -> Int {
        leads.count { $0 + delay >= 0 }
    }

    /// The lead that `share` of the lines reach, or nil without lines: 0.5 gives the median, 0.95 the lead nearly
    /// every line has.
    public func lead(reachedBy share: Double) -> Double? {
        guard !leads.isEmpty else { return nil }
        let sorted = leads.sorted(by: >)
        let place = Int((share * Double(sorted.count)).rounded(.up)) - 1
        return sorted[min(max(place, 0), sorted.count - 1)]
    }

    /// How much later the picture would have to come for `share` of the lines to be there in time.
    public func delay(for share: Double) -> Double {
        max(0, -(lead(reachedBy: share) ?? 0))
    }

    public var summary: String {
        guard let median = lead(reachedBy: 0.5), let nearly = lead(reachedBy: 0.95), let worst = leads.min() else { return "no lines" }
        let timing = String(
            format: "%d lines, %d in time, median %.1f s ahead, 95 of 100 at least %.1f, worst %.1f",
            count, inTime(), median, nearly, worst
        )
        guard !translations.isEmpty else { return timing }
        return timing + String(format: ", translated in %.2f s", translations.sorted()[translations.count / 2])
    }
}
