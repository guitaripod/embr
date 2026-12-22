import Foundation

/// When a streamer read a chat message aloud, in seconds on the stream's own clock.
public struct ReadAloud: Sendable, Hashable {
    public let from: Double
    public let to: Double
    /// The sign the message carries for it.
    public var mark: SubtitleLook.Mark

    public init(from: Double, to: Double, mark: SubtitleLook.Mark = .tick) {
        self.from = from
        self.to = to
        self.mark = mark
    }

    public func marked(with mark: SubtitleLook.Mark) -> ReadAloud {
        ReadAloud(from: from, to: to, mark: mark)
    }
}

/// The messages a streamer was heard reading, each held back until the picture gets there: the device hears the stream
/// several seconds before its viewer does, and a mark ahead of the voice would give the moment away.
public struct AnswerQueue: Sendable, Equatable {
    public struct Answer: Sendable, Equatable {
        public let messageID: String
        public let moment: ReadAloud
        /// Whether the viewer wrote the message.
        public let isOwn: Bool

        public init(messageID: String, moment: ReadAloud, isOwn: Bool) {
            self.messageID = messageID
            self.moment = moment
            self.isOwn = isOwn
        }
    }

    /// Less notice than this is none: the word and the voice would come together.
    public static let notice = 1.0
    /// A waiting answer is let go when the picture is this far from it, as after the viewer went back an hour.
    private static let reach = 600.0

    public private(set) var waiting: [Answer] = []

    public init() {}

    public var isEmpty: Bool { waiting.isEmpty }

    /// Whether there is time to tell the viewer before they hear it.
    public static func givesNotice(_ moment: ReadAloud, picture: Double) -> Bool {
        moment.from - picture >= notice
    }

    public mutating func add(_ answer: Answer) {
        guard !waiting.contains(where: { $0.messageID == answer.messageID }) else { return }
        let place = waiting.firstIndex { $0.moment.from > answer.moment.from } ?? waiting.count
        waiting.insert(answer, at: place)
    }

    /// Takes out the answers whose first word the picture has reached.
    public mutating func reached(by picture: Double) -> [Answer] {
        waiting.removeAll { $0.moment.from - picture > Self.reach }
        let count = waiting.prefix { $0.moment.from <= picture }.count
        let answers = Array(waiting.prefix(count))
        waiting.removeFirst(count)
        return answers
    }

    public mutating func removeAll() {
        waiting = []
    }
}

/// Accounts that write for a channel by themselves. A streamer often says what their bot posts, which answers nobody.
public enum ChatBots {
    private static let logins: Set<String> = [
        "nightbot", "streamelements", "streamlabs", "fossabot", "moobot", "sery_bot", "wizebot", "botisimo", "soundalerts",
        "streamstickers", "own3d", "kofistreambot", "tangiabot", "blerp", "streamlootsbot", "pokemoncommunitygame", "commanderroot",
        "coebot", "deepbot", "phantombot", "ankhbot", "streamavatars", "wzbot", "frostytoolsdotcom", "restreambot"
    ]

    public static func contains(_ login: String) -> Bool {
        logins.contains(login.lowercased())
    }
}
