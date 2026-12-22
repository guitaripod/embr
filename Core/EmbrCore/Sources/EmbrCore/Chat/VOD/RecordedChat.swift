import Foundation

/// The stretch of a recording's chat read so far, with no gap in it, and which second to ask Twitch for to read on. Times
/// are when a message was written, in seconds on the stream's own clock.
public nonisolated struct RecordedChat: Sendable {
    /// Twitch files a message 0.7 to 1.7 seconds before it was written, counted from when it entered the recording.
    private static let filedAhead: Double = 0.7
    /// A message is in the recording's chat 1 to 3 seconds after it was written.
    private static let settles: Double = 5
    private static let most = 1500
    private static let pruned = 500

    public let recording: RunningRecording
    public private(set) var messages: [ChatMessage] = []
    /// From when to when every message is in `messages`, from 0 when it holds the first one there is; nil until the first
    /// page.
    public private(set) var known: ClosedRange<Double>?
    private var ids: Set<String> = []
    /// How many pages in a row brought nothing new, as when one second holds more than a page.
    private var stuck = 0

    public init(of recording: RunningRecording) {
        self.recording = recording
    }

    /// The second a message written at `moment` is filed under.
    public func offset(at moment: Double) -> Int {
        max(0, Int((moment - recording.createdAt.timeIntervalSince1970 - Self.filedAhead).rounded(.down)))
    }

    /// The second to ask for to learn what came after what is known.
    var next: Int? {
        known.map { offset(at: $0.upperBound) + stuck }
    }

    public func messages(after start: Double, through end: Double) -> ArraySlice<ChatMessage> {
        guard start < end else { return [] }
        return messages[messages.countWritten(through: start) ..< messages.countWritten(through: end)]
    }

    /// Takes in the page `offset` was asked for. An empty one says there is nothing before it either.
    /// - Parameters:
    ///   - moment: where the viewer is, to keep what is around it when there is too much.
    ///   - now: the time on the stream's clock.
    ///   - replaces: whether a page that does not touch what is known takes its place, or is left out.
    mutating func take(_ page: RecordedChatPage, askedAt offset: Int, around moment: Double, now: Double, replaces: Bool) {
        let asked = recording.createdAt.timeIntervalSince1970 + Double(offset) + Self.filedAhead
        let isFirst = !page.hasEarlier || page.messages.isEmpty
        let from = isFirst ? 0 : min(page.messages[0].written, asked)
        let last = max(page.messages.last?.written ?? asked, from)
        let to = page.hasLater ? last : max(last, now - Self.settles)
        guard let known, to >= known.lowerBound, from <= known.upperBound || goesOn(at: offset, from: known) else {
            guard replaces || known == nil else { return }
            messages = page.messages
            ids = Set(messages.map(\.id))
            known = from...to
            stuck = 0
            return
        }
        let fresh = page.messages.filter { ids.insert($0.id).inserted }
        if !fresh.isEmpty { messages = (messages + fresh).sorted { $0.timestamp < $1.timestamp } }
        stuck = fresh.isEmpty && from >= known.lowerBound && to <= known.upperBound ? stuck + 1 : 0
        self.known = min(from, known.lowerBound)...max(to, known.upperBound)
        prune(around: moment)
    }

    /// Whether `offset` is the second after one that holds more than a page. What a page leaves out of a second cannot be
    /// asked for, so the chat goes on without it.
    private func goesOn(at offset: Int, from known: ClosedRange<Double>) -> Bool {
        stuck > 0 && offset == self.offset(at: known.upperBound) + stuck
    }

    private mutating func prune(around moment: Double) {
        guard messages.count > Self.most, let known else { return }
        if messages.countWritten(through: moment) > Self.most / 2 {
            messages.removeFirst(Self.pruned)
            self.known = messages[0].written...known.upperBound
        } else {
            messages.removeLast(Self.pruned)
            self.known = known.lowerBound...messages[messages.count - 1].written
        }
        ids = Set(messages.map(\.id))
    }
}

nonisolated extension ChatMessage {
    /// When it was written, on the stream's clock.
    var written: Double { timestamp.timeIntervalSince1970 }
}

nonisolated extension RandomAccessCollection where Element == ChatMessage, Index == Int {
    /// How many of these, sorted by when they were written, were written by `moment`.
    func countWritten(through moment: Double) -> Int {
        var low = startIndex, high = endIndex
        while low < high {
            let middle = (low + high) / 2
            if self[middle].written <= moment { low = middle + 1 } else { high = middle }
        }
        return low - startIndex
    }
}
