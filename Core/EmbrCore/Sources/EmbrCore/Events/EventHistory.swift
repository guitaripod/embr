import Foundation

/// How a poll's or a prediction's shares moved while the page watched it: one sample per change, thinned to every
/// other sample once it holds `limit`, so a twenty-minute prediction keeps its shape in a bounded list.
public nonisolated struct EventHistory: Sendable, Equatable {
    public struct Sample: Sendable, Equatable {
        public let time: Double
        public let shares: [Double]
    }

    public private(set) var eventID: String?
    public private(set) var samples: [Sample] = []
    public let limit: Int

    public init(limit: Int = 120) {
        self.limit = max(4, limit)
    }

    /// Adds where the tally stands now. A different event starts over; a tally whose shares have not moved is skipped,
    /// except that the newest time is kept so the line reaches the present.
    public mutating func record(_ tally: EventTally, at time: Double) {
        if tally.id != eventID {
            eventID = tally.id
            samples = []
        }
        let shares = tally.rows.map(\.share)
        if let last = samples.last, last.shares.count != shares.count {
            samples = []
        }
        if samples.count >= 2, let last = samples.last, last.shares == shares, samples[samples.count - 2].shares == shares {
            samples[samples.count - 1] = Sample(time: time, shares: shares)
            return
        }
        samples.append(Sample(time: time, shares: shares))
        if samples.count > limit { thin() }
    }

    public mutating func reset() {
        eventID = nil
        samples = []
    }

    /// Keeps the first, the last and every other sample between them.
    private mutating func thin() {
        guard let last = samples.last else { return }
        var kept = samples.dropLast().enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element)
        kept.append(last)
        samples = kept
    }
}
