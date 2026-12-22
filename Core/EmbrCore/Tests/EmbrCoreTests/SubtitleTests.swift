import Foundation
import Testing
@testable import EmbrCore

@Suite("Subtitle choices")
struct SubtitleChoiceTests {
    @Test("Every choice comes back from what settings keep for it, and anything unknown is off")
    func stored() {
        for choice in [SubtitleChoice.off, .asSpoken, .translated("en"), .translated("pt-BR"), .translated("zh-Hant")] {
            #expect(SubtitleChoice(stored: choice.stored) == choice)
        }
        for text in ["", "to:", "on", "en"] { #expect(SubtitleChoice(stored: text) == .off) }
    }

    @Test("A choice for foreign streams never shows on a stream the viewer understands")
    func twoChoices() {
        var preferences = SubtitlePreferences.standard
        let reads = ["fi-FI", "en-US"]
        #expect(preferences.choice(for: "ja", reading: reads) == .off)
        preferences.choose(.translated("en"), for: "ja", reading: reads)
        #expect(preferences.choice(for: "es-MX", reading: reads) == .translated("en"))
        #expect(preferences.choice(for: "en-GB", reading: reads) == .off)
        #expect(preferences.choice(for: nil, reading: reads) == .translated("en"), "an unnamed language counts as foreign")
        preferences.choose(.asSpoken, for: "en", reading: reads)
        #expect(preferences.choice(for: "fi", reading: reads) == .asSpoken)
        #expect(preferences.choice(for: "ja", reading: reads) == .translated("en"))
        preferences.choose(.off, for: "ko", reading: reads)
        #expect(preferences.choice(for: "ja", reading: reads) == .off)
    }

    @Test("Translating into the language already spoken is reading it as spoken")
    func sameLanguage() {
        let preferences = SubtitlePreferences(foreign: "to:en")
        #expect(preferences.choice(for: "en-US", reading: ["fi"]) == .asSpoken)
        #expect(preferences.choice(for: "de", reading: ["fi"]) == .translated("en"))
    }

    @Test("One unreadable field never costs the viewer the others")
    func lenientDecoding() throws {
        let json = #"{"own":"spoken","foreign":7,"scale":"big","atTop":true,"onMobileData":null,"future":1}"#
        let preferences = try JSONDecoder().decode(SubtitlePreferences.self, from: Data(json.utf8))
        #expect(preferences == SubtitlePreferences(own: "spoken", atTop: true))
        #expect(preferences.textScale == 1 && preferences.hidesSlurs && !preferences.usesMobileData)
        #expect(SubtitlePreferences(scale: 40).textScale == 2)
        let round = try JSONDecoder().decode(SubtitlePreferences.self, from: JSONEncoder().encode(preferences))
        #expect(round == preferences)
    }
}

@Suite("Subtitle pages")
struct SubtitleTypesetterTests {
    /// Every letter one wide, a dense one two.
    private func typesetter(_ width: Double, rows: Int = 2) -> SubtitleTypesetter {
        SubtitleTypesetter(width: width, rows: rows) { text in
            text.reduce(0) { $0 + (SpokenLanguage.isDense($1) ? 2 : 1) }
        }
    }

    private func width(_ row: String) -> Int { row.reduce(0) { $0 + (SpokenLanguage.isDense($1) ? 2 : 1) } }

    @Test("A short line is one row, and a longer one two rows of about the same length")
    func rows() {
        let short = typesetter(40).pages(of: "Good evening everyone", from: 3, to: 5)
        #expect(short == [SubtitlePage(rows: ["Good evening everyone"], from: 3, to: 5)])
        let long = typesetter(40).pages(of: "and today we are finally going to see how this ends", from: 0, to: 4)
        #expect(long.count == 1 && long[0].rows.count == 2)
        #expect(abs(width(long[0].rows[0]) - width(long[0].rows[1])) < 12, "\(long[0].rows)")
    }

    @Test("A long line is split where a clause ends, and each page gets its share of the time")
    func pages() {
        let text = "I waited for this the whole week, and when it came out I could not even play it once"
        let pages = typesetter(30).pages(of: text, from: 10, to: 18)
        #expect(pages.count == 2, "\(pages)")
        #expect(pages[0].rows.last?.hasSuffix("week,") == true, "\(pages)")
        #expect(pages[0].from == 10 && abs(pages[1].to - 18) < 1e-9 && pages[0].to == pages[1].from)
        #expect(pages[1].to - pages[1].from > pages[0].to - pages[0].from)
    }

    @Test("Nothing is lost, no row is too wide and time never runs backwards, whatever is said")
    func properties() {
        var generator = SeededGenerator(seed: 11)
        let words = ["a", "no,", "yes.", "stream", "honestly", "congratulations", "the", "to", "you", "supercalifragilistic", "wait!", "日本語を", "話します。", "ok"]
        for _ in 0 ..< 600 {
            let text = (0 ..< Int.random(in: 1 ... 45, using: &generator)).map { _ in words.randomElement(using: &generator) ?? "a" }.joined(separator: " ")
            let limit = Double(Int.random(in: 14 ... 60, using: &generator)), rows = Int.random(in: 1 ... 3, using: &generator)
            let pages = typesetter(limit, rows: rows).pages(of: text, from: 5, to: 12)
            let read = pages.flatMap(\.rows).joined().filter { !$0.isWhitespace }
            #expect(read == text.filter { !$0.isWhitespace })
            #expect(pages.allSatisfy { !$0.rows.isEmpty && $0.rows.count <= rows })
            #expect(pages.allSatisfy { $0.rows.allSatisfy { Double(width($0)) <= limit } }, "\(limit) \(pages.map(\.rows))")
            #expect(pages.first?.from == 5 && abs((pages.last?.to ?? 0) - 12) < 1e-6)
            #expect(zip(pages, pages.dropFirst()).allSatisfy { abs($0.to - $1.from) < 1e-9 && $0.to > $0.from })
        }
    }

    @Test("Japanese breaks between words and never begins a row with a closing mark")
    func japanese() {
        let pages = typesetter(24).pages(of: "今日はみんなと一緒に新しいゲームを遊びたいと思います。よろしくお願いします。", from: 0, to: 6)
        let rows = pages.flatMap(\.rows)
        #expect(rows.count > 2)
        #expect(rows.allSatisfy { width($0) <= 24 && !($0.first.map { "。、っー".contains($0) } ?? true) }, "\(rows)")
    }

    @Test("Nothing to say makes no page, and a word wider than the picture is broken")
    func edges() {
        #expect(typesetter(20).pages(of: "  ", from: 0, to: 1).isEmpty)
        let pages = typesetter(10).pages(of: String(repeating: "a", count: 34), from: 0, to: 1)
        #expect(pages.flatMap(\.rows).allSatisfy { $0.count <= 10 })
        #expect(pages.flatMap(\.rows).joined().count == 34)
    }
}
