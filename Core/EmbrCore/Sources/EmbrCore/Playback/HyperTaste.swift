import Foundation

/// What lets a live resolve ask the worker for the session's Hyper Low Latency link.
public enum HyperPass: Sendable, Equatable {
    /// A Founding Member: the signed StoreKit transaction of the supporter purchase, which the worker verifies.
    case member(proof: String)
    /// The one stream a day anyone can try Hyper on (D60).
    case taste
}

/// The calendar day a Hyper taste was spent on, so one stream a day can be tried: a day is the viewer's own, from
/// midnight to midnight where they are.
public nonisolated struct HyperTasteDay: Sendable, Equatable {
    public let key: String

    public init(key: String) {
        self.key = key
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Whether a taste spent on any of these days leaves today's still to try.
    public static func isAvailable(spent: [HyperTasteDay?], now: Date, calendar: Calendar = .current) -> Bool {
        let today = HyperTasteDay(now, calendar: calendar)
        return !spent.contains { $0 == today }
    }
}
