import Foundation

/// The pieces a row may be broken between in Japanese, Chinese and Thai, which write no spaces between words. A row that
/// begins with a particle, or with an ending of the word before it, makes a reader stumble, so such a word stays with the
/// one it follows: 床が and 崩れることだ, never が or ことだ at the head of a row.
nonisolated enum SpokenPhrases {
    /// The pieces of `run`, each no wider than `fits` allows as long as its words allow that.
    static func pieces(of run: String, fitting fits: (String) -> Bool) -> [String] {
        joined(words(of: run), fitting: fits)
    }

    /// Puts words that lean on the one before them together with it.
    static func joined(_ words: [String], fitting fits: (String) -> Bool) -> [String] {
        var pieces: [String] = []
        for word in words {
            if let last = pieces.last, mustFollow(word) || leans(word, on: last) && fits(last + word) {
                pieces[pieces.count - 1] += word
            } else {
                pieces.append(word)
            }
        }
        return pieces
    }

    /// Whether a word may not begin a row whatever stands before it: small kana, the long vowel mark and closing marks.
    static func mustFollow(_ word: String) -> Bool {
        word.first.map { "ぁぃぅぇぉっゃゅょァィゥェォッャュョーゝゞ々」』）】〉》".contains($0) || clauseEnds.contains($0) } ?? true
            || word.allSatisfy { !$0.isLetter && !$0.isNumber }
    }

    static let clauseEnds: Set<Character> = [",", ";", ":", ".", "?", "!", "…", "、", "，", "。", "？", "！", "।", "؟", "،", "—"]

    /// Whether `word` is a particle, an ending or a helping verb of `last`. Nothing leans on the end of a clause, where
    /// でも means "but" and だから "so".
    private static func leans(_ word: String, on last: String) -> Bool {
        guard let end = last.last, end.isLetter || end.isNumber else { return false }
        let core = String(word.prefix { $0.isLetter || $0.isNumber })
        let followsNoun = !isHiragana(end)
        if chineseEndings.contains(core) { return true }
        guard core.allSatisfy(isHiragana), !standAlone.contains(core) else { return false }
        if conjunctions.contains(core) { return followsNoun }
        if doing.contains(where: core.hasPrefix) { return followsNoun || !"をがはにもとでてのへやかねよなくら".contains(end) }
        if ["て", "で", "じゃ", "く"].contains(where: last.hasSuffix), helping.contains(where: core.hasPrefix) { return true }
        if ["と", "って"].contains(where: last.hasSuffix), core.hasPrefix("いう") || core.hasPrefix("いっ") { return true }
        let head = heads.first(where: core.hasPrefix) ?? ""
        return isMadeOfParticles(core.dropFirst(head.count))
    }

    private static func isMadeOfParticles(_ text: Substring) -> Bool {
        text.isEmpty || particles.contains { text.hasPrefix($0) && isMadeOfParticles(text.dropFirst($0.count)) }
    }

    private static func isHiragana(_ letter: Character) -> Bool {
        letter.unicodeScalars.allSatisfy { (0x3041 ... 0x309F).contains($0.value) || $0 == "ー" }
    }

    private static let particles = [
        "けれども", "けれど", "でしょう", "んです", "ながら", "ばかり", "くらい", "ぐらい", "だろう", "でした", "だった", "でしょ", "じゃん", "なんて", "から", "まで", "より", "だけ", "しか",
        "ほど", "ならば", "なら", "とか", "など", "けど", "です", "んだ", "んで", "じゃ", "って", "っけ", "っす", "たり", "ずつ", "こそ", "さえ", "は", "が", "を", "に", "へ", "と", "で", "も", "の", "や", "か", "ね", "よ",
        "な", "わ", "ぞ", "ぜ", "さ", "し", "だ", "ば"
    ]
    /// Nouns that only round off what stands before them, and what is hung on a name.
    private static let heads = ["みたい", "ところ", "ちゃん", "こと", "もの", "わけ", "はず", "ため", "まま", "とこ", "よう", "さん", "くん", "さま", "たち"]
    /// Words made of the letters of particles that mean something by themselves.
    private static let standAlone: Set<String> = ["なに", "なにか", "なにが", "なにを", "なにも", "なには", "もし", "はし", "よし", "さとし", "もも", "はは", "やや"]
    private static let conjunctions: Set<String> = ["でも", "だから", "だけど", "だと", "だが", "ですが", "ですから", "ですけど", "なので", "なのに", "だって"]
    /// Forms of する and できる, which make a verb of the noun before them.
    private static let doing = ["する", "すれ", "した", "して", "しま", "しな", "しよ", "しちゃ", "しろ", "され", "させ", "でき", "いたし"]
    private static let helping = [
        "いる", "いた", "いて", "いま", "いない", "いなか", "みる", "みて", "みた", "みよ", "みま", "おく", "おい", "おき", "くる", "きた", "きて", "きま", "いく", "いった", "いって", "いき", "しま", "くれ", "もら", "もらえ", "あげ",
        "くださ", "ほし", "ある", "あり", "あっ", "ない", "なか", "なく", "なけ", "ござい"
    ]
    /// Chinese particles, and the words a thing is counted with.
    private static let chineseEndings: Set<String> = [
        "的", "了", "着", "著", "过", "過", "吗", "嗎", "呢", "吧", "啊", "呀", "嘛", "啦", "喔", "耶", "们", "們", "地", "得",
        "个", "個", "次", "位", "场", "場", "局"
    ]

    /// The words of `run` with their marks. Japanese is broken where a line may be, which keeps a verb and its endings in
    /// one piece; the system looks for Chinese and Thai words only when asked for words.
    static func words(of run: String) -> [String] {
        #if canImport(Darwin)
        let words = run.contains(where: isKana) ? linePieces(of: run) : wordPieces(of: run)
        return words.joined() == run ? words : run.map(String.init)
        #else
        return run.map(String.init)
        #endif
    }

    #if canImport(Darwin)
    private static func linePieces(of run: String) -> [String] {
        let text = run as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, text, CFRange(location: 0, length: text.length), kCFStringTokenizerUnitLineBreak, Locale(identifier: "ja") as CFLocale
        )
        var pieces: [String] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            pieces.append(text.substring(with: NSRange(location: range.location, length: range.length)))
        }
        return pieces
    }

    private static func wordPieces(of run: String) -> [String] {
        var pieces: [String] = [], reached = run.startIndex
        run.enumerateSubstrings(in: run.startIndex ..< run.endIndex, options: .byWords) { word, range, _, _ in
            if range.lowerBound > reached { pieces.append(String(run[reached ..< range.lowerBound])) }
            if let word { pieces.append(word) }
            reached = range.upperBound
        }
        if reached < run.endIndex { pieces.append(String(run[reached...])) }
        return pieces
    }
    #endif

    private static func isKana(_ letter: Character) -> Bool {
        letter.unicodeScalars.contains { (0x3041 ... 0x30FF).contains($0.value) }
    }
}
