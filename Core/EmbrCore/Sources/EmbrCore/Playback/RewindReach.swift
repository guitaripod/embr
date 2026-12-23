import Foundation

/// Where on a live stream the picture can be and what plays it there. The live playlist, the tape of the last minutes
/// and the running recording share one clock, so a moment is the same number in all three, and going back is a change of
/// what is playing, never of the time everything else is told in.
public nonisolated struct RewindReach: Sendable, Equatable {
    public enum Place: String, Sendable, Equatable {
        case live, tape, recording
    }

    public struct Stop: Sendable, Equatable {
        public let place: Place
        public let moment: Double

        public init(place: Place, moment: Double) {
            self.place = place
            self.moment = moment
        }
    }

    /// This close to live there is nothing left to catch up with.
    public static let arrival: Double = 3
    /// AVPlayer stays three target durations from the end of a growing playlist: 2 seconds each on the tape, 10 on a recording.
    static let tapeHold: Double = 6
    static let recordingHold: Double = 30
    /// The tape's oldest piece is about to leave it, so nothing opens this close to its beginning.
    static let tapeMargin: Double = 4
    /// A piece read this long before its span was up is still served, so a tape nobody read for a while is not trusted
    /// beyond it.
    static let tapeGrace: Double = 12
    /// Twitch adds a piece to a recording at most this long after it was made.
    static let recordingLag: Double = 13

    /// The moment the live picture shows.
    public let live: Double
    private let tape: ClosedRange<Double>?
    private let recording: ClosedRange<Double>?

    /// - Parameters:
    ///   - now: the time on the stream's clock.
    ///   - latency: how far behind it the live picture plays.
    ///   - tape: what the tape of the last minutes holds.
    ///   - recording: when the running recording begins, nil without one.
    public init(now: Double, latency: Double, tape: ClosedRange<Double>?, recording: Double?) {
        live = now - latency
        self.tape = tape.flatMap {
            Self.range(max($0.lowerBound, now - LiveTape.span - Self.tapeGrace) + Self.tapeMargin, $0.upperBound - Self.tapeHold)
        }
        self.recording = recording.flatMap { Self.range($0, now - Self.recordingLag - Self.recordingHold) }
    }

    /// The oldest moment that can be gone back to.
    public var oldest: Double? {
        [tape?.lowerBound, recording?.lowerBound].compactMap { $0 }.min()
    }

    /// How many seconds behind live the oldest moment is, 0 when there is nothing to go back to.
    public var furthest: Double {
        oldest.map { max(0, live - $0) } ?? 0
    }

    public var isRecorded: Bool { recording != nil }

    public func behind(at moment: Double) -> Double { max(0, live - moment) }

    /// Where to play `moment` from: what is playing already when it holds it, since changing over costs half a second,
    /// then the tape, which plays closer to live, then the recording. A moment nothing holds becomes the nearest one
    /// something does.
    public func stop(at moment: Double, from place: Place) -> Stop {
        guard moment < live - Self.arrival else { return Stop(place: .live, moment: live) }
        let ranges: [(Place, ClosedRange<Double>)] = [(.tape, tape), (.recording, recording)].compactMap { place, range in range.map { (place, $0) } }
        let holding = ranges.filter { $0.1.contains(moment) }
        if let stay = holding.first(where: { $0.0 == place }) ?? holding.first { return Stop(place: stay.0, moment: moment) }
        let nearest = ranges.map { ($0.0, min(max(moment, $0.1.lowerBound), $0.1.upperBound)) }
            .min { abs($0.1 - moment) < abs($1.1 - moment) }
        guard let nearest else { return Stop(place: .live, moment: live) }
        return Stop(place: nearest.0, moment: nearest.1)
    }

    /// Where a picture that failed goes on once the stream is over: in the recording, which has what the tape can no longer
    /// get. Nil when the recording has nothing of that moment.
    public func rescue(at moment: Double) -> Stop? {
        let stop = stop(at: moment, from: .recording)
        return stop.place == .recording ? stop : nil
    }

    /// Where to go on from `stop` when what plays there has no more of it: the picture caught up with live, came to the
    /// end of the tape or the recording, or was left standing until its piece had gone. Nil while it can go on.
    public func next(after stop: Stop) -> Stop? {
        let range = stop.place == .tape ? tape : stop.place == .recording ? recording : nil
        guard stop.place != .live else { return nil }
        guard stop.moment < live - Self.arrival, let range else { return Stop(place: .live, moment: live) }
        if stop.moment >= range.upperBound - Self.runOut {
            let onward = self.stop(at: stop.moment, from: stop.place == .tape ? .recording : .tape)
            return onward.place == stop.place || onward.moment < stop.moment - 1 ? Stop(place: .live, moment: live) : onward
        }
        guard stop.moment < range.lowerBound - Self.tapeMargin else { return nil }
        return self.stop(at: stop.moment, from: stop.place)
    }

    /// Where a viewer who watches faster than normal goes on from `stop` once what plays there has too little ahead of the
    /// picture for that: from the recording to the tape, which reaches closer to live, and from the tape to live, or to the
    /// recording where an ad break holds the tape up. Nil until the tape holds that moment too.
    public func hurry(from stop: Stop) -> Stop? {
        switch stop.place {
        case .live: nil
        case .tape: recording?.contains(stop.moment) == true ? Stop(place: .recording, moment: stop.moment) : Stop(place: .live, moment: live)
        case .recording: tape?.contains(stop.moment) == true ? Stop(place: .tape, moment: stop.moment) : nil
        }
    }

    /// How much picture is left when the next place is made ready.
    private static let runOut: Double = 1.5

    private static func range(_ from: Double, _ to: Double) -> ClosedRange<Double>? {
        from < to ? from...to : nil
    }
}

/// How a live stream's scrubber divides its track. The last ten minutes get at least half of it, because that is where
/// people go back to, however many hours the stream has behind it.
public nonisolated enum RewindScale {
    private static let evenUpTo: Double = 1200

    /// The seconds behind live at `fraction` of the track, whose right end is live.
    public static func behind(at fraction: Double, furthest: Double) -> Double {
        guard furthest > 0 else { return 0 }
        return furthest * pow(1 - min(max(fraction, 0), 1), bend(furthest))
    }

    public static func fraction(behind: Double, furthest: Double) -> Double {
        guard furthest > 0 else { return 1 }
        return 1 - pow(min(max(behind / furthest, 0), 1), 1 / bend(furthest))
    }

    private static func bend(_ furthest: Double) -> Double {
        max(1, log2(furthest / evenUpTo) + 1)
    }
}

/// Whether chat stays with the live stream or goes back with the picture. Half a minute back chat is still about what is
/// on the picture and the viewer still takes part in it; from a minute it gives away what they have not seen yet.
public nonisolated enum RewindChat {
    /// How long after a picture was made the chat about it is shown with it. Twitch leaves 4.2 seconds in the chat of its
    /// recordings: nobody can have written about something sooner.
    public static let lead: Double = 4
    private static let leaves: Double = 60
    private static let returns: Double = 45

    public static func isBack(behind: Double, was: Bool) -> Bool {
        behind > (was ? returns : leaves)
    }
}
