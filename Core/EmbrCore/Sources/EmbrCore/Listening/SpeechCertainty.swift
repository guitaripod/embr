/// How far to trust what the speech engine writes down, which tells when a streamer speaks another language than the one
/// it was told to listen for: then it writes nonsense, or next to nothing, and is hardly sure of a word.
///
/// Doubt adds up over the words it is less than fairly sure of and is taken back by the ones it is. In eight hours of
/// English, Spanish, French, Japanese and Portuguese streams, five minutes of each of 103, it never called the right
/// language wrong, though English mumbled over gunfire came close. Of 44 streams in the other four languages heard as
/// English it named 27, half of them within 80 seconds; most it missed had next to nothing written down (December 2026).
/// Songs score like clear speech.
public struct SpeechCertainty: Sendable, Equatable {
    /// Whether what is written down makes no sense, because it is another language.
    public private(set) var isLost = false
    /// When the words began that raised the doubt there is.
    public private(set) var doubtedFrom: Double?
    private var doubt = 0.0

    /// An engine this sure of a word, from 0 to 1, neither raises doubt nor takes it back.
    static let fair = 0.45
    static let limit = 24.0
    /// The most trust clear speech can build up.
    static let trust = 30.0
    /// A long stretch settled at once counts no more than this many letters.
    static let longest = 100

    public init() {}

    /// Takes in how sure the engine was of words it settled, said from `moment` on. True when that changes `isLost`.
    public mutating func note(letters: Int, certainty: Double, from moment: Double) -> Bool {
        doubt += Double(min(letters, Self.longest)) * (Self.fair - certainty)
        doubt = min(Self.limit, max(-Self.trust, doubt))
        doubtedFrom = doubt > 0 ? doubtedFrom ?? moment : nil
        let wasLost = isLost
        isLost = doubt >= Self.limit || wasLost && doubt > 0
        return isLost != wasLost
    }
}
