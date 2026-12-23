import Foundation

/// Subtitles for a picture only the player itself can draw on, as in picture in picture: what stands on it moment by
/// moment, written a little ahead of the picture and handed over as a live playlist of one-second WebVTT pieces.
///
/// AVPlayer takes no caption piece from an app's own loader (it stops playing when it gets one), so every piece is a
/// data address inside the playlist, and it draws a piece that was listed two seconds before the picture gets to it and
/// none that comes a second before. A list shorter than fourteen seconds holds the picture up for a second or two as
/// captions are turned on, and one that ends five seconds or more before what the player has loaded makes it throw all of
/// that away, stand for seven seconds and go on where the loaded part ended. So the first list reaches nearly as far as
/// the player does, and the track comes back to its lead from there. The list may never stand still nor have a hole:
/// once it has not grown for four seconds the player stops the picture, for a few seconds when what is missing is listed
/// later and for good when the list goes on somewhere else instead. So it grows by the clock while the picture stands
/// too, and keeps every second since the picture for when that goes on. A piece that comes back in the least changed
/// stops the picture as well, so each stays as it was given first (measured on iOS 27.3, December 2026).
public struct CaptionTrack: Sendable, Equatable {
    /// Ties the stream's clock to the one the video's encoder stamps it with, which WebVTT goes by.
    public struct Tie: Sendable, Equatable {
        public let moment: Double
        public let stamp: Double

        public init(moment: Double, stamp: Double) {
            self.moment = moment
            self.stamp = stamp
        }

        /// Whether both say the same of where the picture is, which they do until the streamer's encoder begins anew.
        public func agrees(with other: Tie) -> Bool {
            let apart = (stamp - moment) - (other.stamp - other.moment)
            return abs(apart.remainder(dividingBy: CaptionTrack.stampSpan)) < Self.tolerance
        }

        /// Nobody sees words come this much too early or too late.
        private static let tolerance = 0.2
    }

    /// How the words look, as far as WebVTT can wear it. The player always draws a box behind them.
    public struct Dress: Sendable, Equatable {
        let rules: [String]

        /// The words as the viewer set them for every caption in iOS, `size` times as large.
        public init(size: Double) {
            rules = ["font-size: \(Int((size * 100).rounded()))%"]
        }

        /// The words in a look: their color, the typeface nearest to its own that has a name, and what stands behind them,
        /// which for a look without any is the black or white its words are read on.
        public init(_ look: SubtitleLook, size: Double) {
            let readable: ChatStyle.Ink = look.text.contrast(with: .black) >= look.text.contrast(with: .white) ? .black : .white
            var rules = Dress(size: size).rules + ["color: \(Self.css(look.readableText))", "background-color: \(Self.css(look.backing == .none ? readable : look.back))"]
            if let family = Self.family(of: look.typeface) { rules.append("font-family: \(family)") }
            self.rules = rules
        }

        private static func css(_ ink: ChatStyle.Ink) -> String {
            "#" + String(format: "%06X", ink.rgb)
        }

        private static func family(of typeface: ChatStyle.Typeface) -> String? {
            switch typeface {
            case .rounded: "Arial Rounded MT Bold"
            case .serif: "Georgia"
            case .mono: "Menlo"
            case .standard: nil
            }
        }
    }

    private struct Change: Sendable, Equatable {
        let at: Double
        let text: String
    }

    /// The name of the caption rendition in the master playlist, by which the player's choice of it is found.
    public static let name = "Embr"
    /// How many seconds ahead of the picture the track is written.
    public static let lead = 3.0
    /// How many seconds before the end of what the player has loaded the first list ends at most, whole seconds aside: the
    /// next piece of the picture, two seconds long, may come in before the player has read it.
    private static let shortfall = 2.0
    /// How many pieces the playlist lists at least, as long as Twitch's own, and the most it keeps for a picture that stands.
    static let listed = 30
    static let kept = 120
    /// A picture this far short of what is written catches up while the track grows at half its pace.
    private static let slack = 0.5
    /// Longer than this without a word from the page and the track goes on by itself.
    private static let patience = 1.0
    private static let briefest = 0.04
    private static let ticksPerSecond = 90_000.0
    /// MPEG time stamps are 33 bits long, so they begin again after about a day.
    private static let stampMask: Int64 = 0x1_FFFF_FFFF
    private static let stampSpan = Double(stampMask + 1) / ticksPerSecond

    private let begins: Double
    /// The moment the first list has to reach, for the player to keep what it has loaded.
    private let reach: Double
    private var picture: Double
    /// When the track grew last, on a clock that never stops.
    private var grownAt: Double
    private var changes: [Change] = []
    /// The pieces the player was given, by their second.
    private var given: [Int: String] = [:]
    private var listedFrom = 0
    /// The moment up to which it is settled what stands on the picture.
    public private(set) var written: Double

    /// The playlist of a player that asks before anything is written.
    public static let nothing = "#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:0\n"

    /// A track for a picture at `picture`, which begins a playlist's length before it, in a player that has the next
    /// `loaded` seconds already.
    public init(around picture: Double, loaded: Double = 0, at now: Double) {
        begins = (picture - Double(Self.listed)).rounded(.down)
        reach = picture + loaded - Self.shortfall
        written = begins
        grownAt = now
        self.picture = picture
    }

    /// Where the track has to be written to now that the picture is at `picture`, or nil while the player cannot say:
    /// `lead` ahead of it or as far as the first list has to reach, and on by the clock at least.
    public mutating func goal(for picture: Double?, isMoving: Bool, at now: Double) -> Double {
        let elapsed = max(0, now - grownAt)
        grownAt = now
        if let picture { self.picture = picture }
        let isFar = isMoving && written - self.picture > Self.lead + Self.slack
        return max(self.picture + Self.lead, reach, written + elapsed * (isFar ? 0.5 : 1))
    }

    /// Writes on: `text`, a row to a line, stands on the picture from where the track had got to up to `moment`.
    public mutating func write(_ text: String, until moment: Double) {
        guard moment > written else { return }
        let text = Self.escaped(text)
        if changes.last?.text != text { changes.append(Change(at: written, text: text)) }
        written = moment
        while changes.count > 1, changes[1].at < Double(first) { changes.removeFirst() }
    }

    /// Goes on without words when the page has not written for longer than it should.
    public mutating func keepUp(at now: Double) {
        guard now - grownAt > Self.patience else { return }
        write("", until: goal(for: nil, isMoving: false, at: now))
    }

    /// Whether the picture is where the track can go on for it. One that was taken back before its beginning is not.
    public func covers(_ picture: Double) -> Bool {
        picture >= begins
    }

    /// The first second the playlist lists.
    private var first: Int {
        let end = Int(written.rounded(.down))
        return max(Int(begins), min(end - Self.listed, Int(picture.rounded(.down)) - 2), end - Self.kept)
    }

    /// The playlist of the newest whole seconds. The tie, the look and whether the words stand at the head of the picture
    /// go for the pieces that are new in it.
    public mutating func playlist(tiedTo tie: Tie, onTop: Bool = false, dress: Dress? = nil) -> String {
        listedFrom = max(listedFrom, first)
        let seconds = listedFrom ..< max(listedFrom, Int(written.rounded(.down)))
        given = given.filter { seconds.contains($0.key) }
        var lines = ["#EXTM3U", "#EXT-X-VERSION:6", "#EXT-X-TARGETDURATION:1", "#EXT-X-MEDIA-SEQUENCE:\(listedFrom)"]
        for second in seconds {
            let address = given[second] ?? "data:text/vtt;base64," + Data(piece(second, tiedTo: tie, onTop: onTop, dress: dress).utf8).base64EncodedString()
            given[second] = address
            lines.append("#EXT-X-PROGRAM-DATE-TIME:" + LivePlaylistRewriter.format(Date(timeIntervalSince1970: Double(second))))
            lines.append("#EXTINF:1.000,")
            lines.append(address)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// One second of the track as WebVTT. What stands longer is written again in every second it stands in, which the
    /// player draws without a break.
    func piece(_ second: Int, tiedTo tie: Tie, onTop: Bool = false, dress: Dress? = nil) -> String {
        let from = Double(second), to = from + 1
        let ticks = Int64(((tie.stamp + from - tie.moment) * Self.ticksPerSecond).rounded()) & Self.stampMask
        var text = "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:\(ticks),LOCAL:00:00:00.000\n"
        if let dress { text += "\nSTYLE\n::cue {\n\(dress.rules.joined(separator: ";\n"));\n}\n" }
        for (index, change) in changes.enumerated() where !change.text.isEmpty {
            let start = max(change.at, from), end = min(index + 1 < changes.count ? changes[index + 1].at : written, to)
            guard end - start > Self.briefest else { continue }
            text += "\n\(Self.clock(start - from)) --> \(Self.clock(end - from))\(onTop ? " line:0" : "")\n\(change.text)\n"
        }
        return text
    }

    private static func clock(_ seconds: Double) -> String {
        String(format: "00:%06.3f", seconds)
    }

    /// The words as WebVTT takes them: its own signs spelled out, and no empty row, which would end the cue.
    private static func escaped(_ text: String) -> String {
        text.split(separator: "\n").map { row in
            row.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }.joined(separator: "\n")
    }
}
