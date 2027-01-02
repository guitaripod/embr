import Foundation

/// What a TV is given to play a live stream from, best first. AirPlay sends the picture's address to the TV, which loads
/// the stream itself and asks this device only for what it cannot open: the playlists the app writes.
public nonisolated enum TVSupply: Int, Sendable, CaseIterable {
    /// What the page plays already, so the TV goes on with the same session, in Hyper too.
    case asPlayed
    /// The usual playlists, still written on this device, for a TV or a network Hyper is too tight for.
    case standard
    /// The worker's playlists, which any receiver opens by itself.
    case worker

    /// What to give a TV that did not get on with this, or nil when there is nothing else.
    public func next(playingHyper: Bool) -> TVSupply? {
        switch self {
        case .asPlayed: playingHyper ? .standard : .worker
        case .standard: .worker
        case .worker: nil
        }
    }
}

/// Watches whether a TV gets on with what it was given, looked at every couple of seconds.
public nonisolated struct TVWatch: Sendable, Equatable {
    public enum Verdict: Sendable, Equatable {
        case fine
        /// It never began to play.
        case refused
        /// It plays, but keeps running out of stream, or has stopped and does not go on.
        case keepsStopping
    }

    /// How long a TV may take to begin, in seconds.
    public static let patience = 12.0
    /// This many stops within `span` seconds are too many.
    public static let stops = 3
    public static let span = 180.0
    /// A TV that played and stands still for this long has stopped for good: the page has loaded the stream again by then.
    public static let standstill = 30.0
    /// A TV that moved on for this many looks in a row has begun.
    private static let looks = 2

    private var waitingSince: Double?
    private var playedLooks = 0
    private var stoppedAt: [Double] = []

    public init() {}

    public private(set) var hasBegun = false

    /// Takes in how the TV is doing. `isAsked` is false while the viewer has it paused or an ad is on, which say nothing.
    public mutating func look(at now: Double, isPlaying: Bool, isAsked: Bool) -> Verdict {
        guard isAsked else {
            waitingSince = nil
            return .fine
        }
        guard !isPlaying else {
            waitingSince = nil
            playedLooks += 1
            if playedLooks >= Self.looks { hasBegun = true }
            return .fine
        }
        if waitingSince == nil {
            waitingSince = now
            if hasBegun, playedLooks > 0 { stoppedAt = stoppedAt.filter { now - $0 < Self.span } + [now] }
        }
        playedLooks = 0
        let wait = waitingSince.map { now - $0 } ?? 0
        guard hasBegun else { return wait >= Self.patience ? .refused : .fine }
        return stoppedAt.count >= Self.stops || wait >= Self.standstill ? .keepsStopping : .fine
    }
}

/// Brings a TV back to live once something has left it behind: a stall, an ad or a dropped connection. AVPlayer does not
/// do that by itself on a TV, where a stream stayed 28 and then 37 seconds behind for a quarter of an hour (2026-12-24).
public nonisolated struct TVCatchUp: Sendable, Equatable {
    public enum Move: Sendable, Equatable {
        /// Jump to live in what plays.
        case jump
        /// Begin again at live, where a jump did not get there.
        case restart
    }

    /// Farther behind its own place than this is left behind.
    public static let slack = 6.0
    /// For this long, so a moment's hold-up is not answered with a jump.
    public static let patience = 10.0
    /// A move has this long to show what it did.
    public static let settling = 20.0
    /// The next first move comes no sooner than this after the last one.
    public static let rest = 60.0

    /// How far behind live the TV plays when nothing holds it up, as far as is known.
    public private(set) var place: Double
    /// How far behind live a TV plays with pieces as long as this stream's.
    public private(set) var usual: Double
    private let pieces: Double
    private var lateSince: Double?
    private var moved: (at: Double, move: Move)?

    /// A TV stands three pieces from the end of what is listed, behind the one being filmed and the one on its way: 8 to
    /// 10.4 s with the two-second pieces most streams come in, and about 18 with the four-second ones of a few.
    private static let usualPieces = 5.0
    /// Hyper lists the piece that is being filmed as well.
    private static let hyperPieces = 2.5

    public init(playsHyper: Bool) {
        pieces = playsHyper ? Self.hyperPieces : Self.usualPieces
        place = pieces * 2
        usual = place
    }

    /// Takes in how long the stream's pieces are, in seconds.
    public mutating func expect(piecesOf length: Double) {
        guard length > 0, abs(length * pieces - usual) > 1 else { return }
        usual = length * pieces
        place = usual
    }

    public static func == (one: TVCatchUp, other: TVCatchUp) -> Bool {
        one.place == other.place && one.lateSince == other.lateSince && one.moved?.at == other.moved?.at && one.moved?.move == other.moved?.move
    }

    /// Takes in how far behind live the TV is, nil while that cannot be said, and says what to do about it. Where neither a
    /// jump nor a fresh start helps, that is where this TV plays, and it is left alone.
    public mutating func look(at now: Double, latency: Double?) -> Move? {
        guard let latency else {
            lateSince = nil
            return nil
        }
        if latency <= usual + Self.slack { place = usual }
        guard latency > place + Self.slack else {
            lateSince = nil
            return nil
        }
        let since = lateSince ?? now
        lateSince = since
        guard now - since >= Self.patience else { return nil }
        guard let last = moved, now - last.at < Self.rest + Self.patience else { return make(.jump, at: now) }
        guard now - last.at >= Self.settling else { return nil }
        if last.move == .jump { return make(.restart, at: now) }
        place = latency
        lateSince = nil
        return nil
    }

    private mutating func make(_ move: Move, at now: Double) -> Move {
        moved = (now, move)
        lateSince = nil
        return move
    }
}
