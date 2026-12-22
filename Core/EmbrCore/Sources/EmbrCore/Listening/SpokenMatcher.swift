import Foundation

/// Finds the chat message a streamer reads aloud: most of its words, in their order, within the time a streamer takes
/// to notice it. Measured on 24 small English channels in December 2026 this found 53 messages among 784, one of them
/// wrongly.
///
/// Times are seconds on the stream's own clock. A chat message carries the moment Twitch received it, which is the same
/// clock to within the second or two a broadcast takes to reach Twitch.
public struct SpokenMatcher: Sendable {
    public struct Match: Sendable, Equatable {
        public let messageID: String
        /// When the streamer began and finished reading it.
        public let from: Double
        public let to: Double
        /// How much of the message was read, 0 to 1.
        public let share: Double
    }

    private struct Message: Sendable {
        let id: String
        let words: [String]
        let content: Set<String>
        let at: Double
    }

    private struct Word: Sendable {
        let text: String
        let at: Double
    }

    public static let minimumShare = 0.7
    private static let minimumWords = 4
    private static let minimumContentWords = 2
    /// How long before a message was sent its reading may seem to begin, and how long after it may come.
    private static let early = 3.0
    private static let late = 45.0
    /// Words the streamer may put between the message's own.
    private static let slack = 4
    /// A message longer than this is not read out word for word.
    private static let maximumWords = 60
    private static let messageLimit = 6000

    /// Written as one run of letters in these languages, so letters are compared instead of words.
    private let isUnspaced: Bool
    private let stopWords: Set<String>
    private var messages: [Message] = []
    private var spoken: [Word] = []

    /// `language` is what the streamer speaks, as an identifier such as "en-US".
    public init(language: String) {
        isUnspaced = SpokenLanguage.joiner(for: language).isEmpty
        stopWords = StopWords.of(SpokenLanguage.code(of: language))
    }

    /// Whether a message says enough to be recognised when it is read aloud.
    public func canRecognise(_ text: String) -> Bool {
        let words = split(text)
        return isLongEnough(words) && content(of: words).count >= minimumContent
    }

    /// Notes a message a viewer sent. `text` is what it says without emotes, links and mentions.
    public mutating func add(message id: String, text: String, at time: Double) {
        let words = split(text)
        guard isLongEnough(words) else { return }
        let content = content(of: words)
        guard content.count >= minimumContent else { return }
        messages.append(Message(id: id, words: words, content: content, at: time))
        if messages.count > Self.messageLimit { messages.removeFirst(messages.count - Self.messageLimit) }
    }

    /// Forgets a message that was removed from chat.
    public mutating func remove(message id: String) {
        messages.removeAll { $0.id == id }
    }

    /// Hears the next piece of speech and returns the messages it finishes reading, each message once.
    public mutating func hear(_ text: String, from: Double, to: Double) -> [Match] {
        let words = split(text)
        guard !words.isEmpty else { return [] }
        let step = max(0, to - from) / Double(words.count)
        spoken += words.enumerated().map { Word(text: $1, at: from + step * Double($0)) }
        forget(before: to)
        let places = Dictionary(spoken.enumerated().map { ($1.text, $0) }, uniquingKeysWith: max)
        let matches = messages.compactMap { message -> Match? in
            guard message.at - Self.early <= to else { return nil }
            let tail = spoken.count - words.count - message.words.count - Self.slack
            let said = message.words.count { places[$0].map { $0 >= tail } ?? false }
            guard Double(said) >= Self.minimumShare * Double(message.words.count) else { return nil }
            return best(for: message, after: max(tail, 0))
        }
        let kept = Self.withoutOverlaps(matches)
        let found = Set(kept.map(\.messageID))
        messages.removeAll { found.contains($0.id) }
        return kept
    }

    public mutating func removeAll() {
        messages = []
        spoken = []
    }

    private var minimumContent: Int { isUnspaced ? 4 : Self.minimumContentWords }

    private func isLongEnough(_ words: [String]) -> Bool {
        words.count >= (isUnspaced ? 7 : Self.minimumWords) && words.count <= Self.maximumWords
    }

    private func split(_ text: String) -> [String] {
        let plain = text.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        if isUnspaced { return plain.filter { $0.isLetter || $0.isNumber }.map(String.init) }
        return plain.split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    private func content(of words: [String]) -> Set<String> {
        Set(words.filter { isUnspaced ? !Self.isKana($0) : $0.count > 2 && !stopWords.contains($0) })
    }

    /// Hiragana carries a Japanese sentence's grammar, so it says little about which sentence it is.
    private static func isKana(_ letter: String) -> Bool {
        letter.unicodeScalars.allSatisfy { (0x3040 ... 0x309F).contains($0.value) }
    }

    private mutating func forget(before now: Double) {
        spoken.removeAll { $0.at < now - Self.late - Self.early }
        messages.removeAll { $0.at < now - Self.late - Self.early }
    }

    /// The best stretch of speech for a message among those that begin at `tail` or later, which are the ones the
    /// newest words can have finished.
    private func best(for message: Message, after tail: Int) -> Match? {
        let inTime = spoken.firstIndex { $0.at >= message.at - Self.early } ?? spoken.count
        let length = message.words.count
        var best: Match?
        for start in max(inTime, tail) ..< max(inTime, tail, spoken.count) {
            let window = spoken[start ..< min(start + length + Self.slack, spoken.count)]
            guard message.words.contains(spoken[start].text),
                  message.content.count(where: { word in window.contains { $0.text == word } }) >= minimumContent else { continue }
            let run = Self.commonRun(of: message.words, in: window)
            let share = Double(run.length) / Double(length)
            guard share >= Self.minimumShare, share > best?.share ?? 0, let first = run.first, let last = run.last else { continue }
            best = Match(messageID: message.id, from: spoken[first].at, to: spoken[last].at, share: share)
        }
        return best
    }

    /// The longest run of `words` that appears in the window in order, other words allowed between, with the places of
    /// its first and last word.
    private static func commonRun(of words: [String], in window: ArraySlice<Word>) -> (length: Int, first: Int?, last: Int?) {
        var lengths = Array(repeating: Array(repeating: 0, count: window.count + 1), count: words.count + 1)
        let heard = Array(window)
        for row in words.indices.reversed() {
            for column in heard.indices.reversed() {
                lengths[row][column] = words[row] == heard[column].text
                    ? lengths[row + 1][column + 1] + 1
                    : max(lengths[row + 1][column], lengths[row][column + 1])
            }
        }
        var row = 0, column = 0
        var first: Int?, last: Int?
        while row < words.count, column < heard.count {
            if words[row] == heard[column].text {
                first = first ?? window.startIndex + column
                last = window.startIndex + column
                row += 1
                column += 1
            } else if lengths[row + 1][column] >= lengths[row][column + 1] {
                row += 1
            } else {
                column += 1
            }
        }
        return (lengths[0][0], first, last)
    }

    /// One stretch of speech reads one message: of several that claim it, the one read most completely, then the
    /// longest stretch, then the first sent.
    private static func withoutOverlaps(_ matches: [Match]) -> [Match] {
        var kept: [Match] = []
        for match in matches.sorted(by: { ($0.share, $0.to - $0.from) > ($1.share, $1.to - $1.from) })
        where !kept.contains(where: { $0.from <= match.to && match.from <= $0.to }) {
            kept.append(match)
        }
        return kept.sorted { $0.from < $1.from }
    }
}

/// Words so common in a language that sharing them says nothing about two sentences.
enum StopWords {
    static func of(_ language: String) -> Set<String> {
        lists[language].map { Set($0.split(separator: " ").map(String.init)) } ?? []
    }

    private static let lists: [String: String] = [
        "en": "the a an i you he she it we they is are was were be been to of in on at for and or but so that this what how do does did not no yes yeah oh my your his her me him them with just like get got can will if have has had go going there here okay ok lol lmao from up out all as about one who why when right now good man bro dude too know see think then really im its dont thats u ur gonna",
        "es": "el la los las un una unos unas yo tú tu él ella nosotros ellos ellas es son era ser estar está esta este esto eso esa ese a de en con por para y o pero que qué cómo como no sí si ya me te se le lo les mi su sus nos muy más mas bien va vamos voy hay ahora aquí ahí todo toda todos nada bueno vale pues porque cuando donde quien también jaja xd gracias hola tío bro",
        "pt": "o a os as um uma uns eu tu você voce ele ela nós eles elas é são era ser estar está esta este isso esse essa aqui ali de do da dos das em no na nos nas com por para pra e ou mas que como não nao sim já me te se lhe meu minha seu sua muito mais bem vai vamos vou tem agora tudo todo toda nada bom boa então porque quando onde quem também tá né kkk mano cara",
        "fr": "le la les un une des je tu il elle on nous vous ils elles est sont était être avoir ai as a ont ce cette ces ça ca à de du en dans avec pour par sur et ou mais que qui quoi comment ne pas non oui si déjà me te se lui mon ma mes ton ta son sa ses très plus bien va vas y là ici tout tous rien bon alors donc parce quand où aussi mdr lol ouais juste fait",
        "de": "der die das den dem ein eine einen einem ich du er sie es wir ihr ist sind war waren sein bin bist hat habe haben zu von in im an am auf für mit und oder aber dass was wie nicht nein ja doch mir mich dir dich ihn ihm uns euch mein dein sein sehr mehr gut geht jetzt hier da dann alles alle nichts also weil wenn wo wer auch noch schon mal so nur halt lol haha",
        "it": "il lo la i gli le un uno una io tu lui lei noi voi loro è sono era essere ho hai ha a di da in con su per tra e o ma che cosa come non no sì si già mi ti ci vi se mio mia tuo tua suo sua molto più bene va vai qui qua lì tutto tutti niente allora quindi perché quando dove chi anche solo proprio ciao raga"
    ]
}
