import Foundation

/// How the channel page's poll and prediction card behaves, as a pure state machine so every rule is testable: a new
/// event arrives open for a few seconds, then folds into a one-line pill that keeps the race and the clock; a result
/// opens it again for a moment and then it leaves by itself; anything the viewer closes stays closed for that event.
public nonisolated struct EventCardPolicy: Sendable, Equatable {
    public enum Arrival: String, Sendable, Equatable, Codable, CaseIterable {
        /// Opens in full, then folds into the pill.
        case open
        /// Arrives as the pill.
        case pill
        /// Never shows.
        case off
    }

    public enum Presentation: Sendable, Equatable {
        case hidden
        case pill
        case open
    }

    public enum Input: Sendable, Equatable {
        /// The latest tally, or nil when the channel has no poll or prediction.
        case tally(EventTally?)
        /// A clock tick, so open cards fold and results leave on time.
        case tick
        /// The viewer opened the pill.
        case open
        /// The viewer folded the card.
        case fold
        /// The viewer closed it for this event.
        case dismiss
        case arrival(Arrival)
    }

    /// How long a new event stays open before it folds.
    public static let openSeconds: Double = 9
    /// How long a result stays before the card leaves by itself.
    public static let resultSeconds: Double = 14

    public private(set) var presentation: Presentation = .hidden
    public private(set) var eventID: String?
    public private(set) var phase: EventTally.Phase?
    public private(set) var foldsAt: Double?
    public private(set) var leavesAt: Double?
    public private(set) var dismissed: Set<String> = []
    public private(set) var arrival: Arrival

    public init(arrival: Arrival = .open) {
        self.arrival = arrival
    }

    public mutating func send(_ input: Input, now: Double) {
        switch input {
        case .tally(let tally): receive(tally, now: now)
        case .tick: tick(now: now)
        case .open: open()
        case .fold: fold()
        case .dismiss: dismiss()
        case .arrival(let arrival): change(arrival)
        }
    }

    private mutating func receive(_ tally: EventTally?, now: Double) {
        guard let tally else {
            clear()
            return
        }
        let isNew = tally.id != eventID
        let wasFinal = phase?.isFinal ?? false
        eventID = tally.id
        phase = tally.phase
        guard arrival != .off, !dismissed.contains(tally.id) else {
            presentation = .hidden
            foldsAt = nil
            leavesAt = nil
            return
        }
        if tally.phase.isFinal {
            guard isNew || !wasFinal else { return }
            if isNew && presentation == .hidden && arrival == .pill {
                presentation = .pill
            } else {
                presentation = arrival == .open ? .open : .pill
            }
            foldsAt = nil
            leavesAt = now + Self.resultSeconds
            return
        }
        guard isNew else { return }
        leavesAt = nil
        if arrival == .open {
            presentation = .open
            foldsAt = now + Self.openSeconds
        } else {
            presentation = .pill
            foldsAt = nil
        }
    }

    private mutating func tick(now: Double) {
        if let leavesAt, now >= leavesAt, let eventID {
            dismissed.insert(eventID)
            presentation = .hidden
            self.leavesAt = nil
            foldsAt = nil
            return
        }
        if let foldsAt, now >= foldsAt {
            self.foldsAt = nil
            if presentation == .open { presentation = .pill }
        }
    }

    private mutating func open() {
        guard presentation == .pill else { return }
        presentation = .open
        foldsAt = nil
    }

    private mutating func fold() {
        guard presentation == .open else { return }
        presentation = .pill
        foldsAt = nil
    }

    private mutating func dismiss() {
        guard let eventID else { return }
        dismissed.insert(eventID)
        presentation = .hidden
        foldsAt = nil
        leavesAt = nil
    }

    private mutating func change(_ arrival: Arrival) {
        self.arrival = arrival
        if arrival == .off {
            presentation = .hidden
            foldsAt = nil
        } else if let eventID, presentation == .hidden, !dismissed.contains(eventID), phase != nil {
            presentation = .pill
        }
    }

    private mutating func clear() {
        presentation = .hidden
        eventID = nil
        phase = nil
        foldsAt = nil
        leavesAt = nil
    }
}
