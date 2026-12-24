import Foundation
import Testing
@testable import EmbrCore

@Suite("What stands on the picture") struct SubtitleStageTests {
    private let typesetter = SubtitleTypesetter(width: 20, rows: 2) { Double($0.count) }

    private func blocks(_ ledger: SpokenLedger, at time: Double, rowLimit: Int = 4) -> [SubtitleStage.Block] {
        var stage = SubtitleStage()
        return stage.blocks(of: ledger, at: time, setting: typesetter, rowLimit: rowLimit) { $0.spoken }
    }

    @Test("a line in time turns its pages as the words are said") func inTime() throws {
        var ledger = SpokenLedger()
        ledger.add(from: 10, to: 16, spoken: "we went down to the river and then we saw the biggest fish of my whole life there", translation: nil, ready: 4)
        #expect(blocks(ledger, at: 9.5).isEmpty)
        let first = try #require(blocks(ledger, at: 10).first), last = try #require(blocks(ledger, at: 15.9).first)
        #expect(first.rows.count <= 2 && last.rows.count <= 2)
        #expect(first.rows != last.rows)
        #expect(first.rows.first?.hasPrefix("we went") == true)
        #expect(last.rows.last?.hasSuffix("there") == true)
        #expect(first.said < 0.2 && last.said > 0.8)
    }

    @Test("a late line starts at its first page, read at a reader's pace") func late() throws {
        var ledger = SpokenLedger()
        let line = ledger.add(from: 10, to: 13, spoken: "we went down to the river and then we saw the biggest fish of my whole life there", translation: nil, ready: 14)
        let first = try #require(blocks(ledger, at: 14).first)
        #expect(first.rows.first?.hasPrefix("we went") == true)
        let end = try #require(blocks(ledger, at: 14 + line.readingTime(in: nil) - 0.3).first)
        #expect(end.rows.last?.hasSuffix("there") == true)
    }

    @Test("a line that turns out to be said later turns its pages then") func moved() throws {
        var ledger = SpokenLedger(), stage = SubtitleStage()
        let line = ledger.add(from: 10, to: 16, spoken: "we went down to the river and then we saw the biggest fish of my whole life there", translation: nil, ready: 4)
        _ = stage.blocks(of: ledger, at: 10, setting: typesetter, rowLimit: 4) { $0.spoken }
        ledger.move(line, from: 15, to: 21)
        #expect(stage.blocks(of: ledger, at: 12, setting: typesetter, rowLimit: 4) { $0.spoken }.isEmpty)
        let first = try #require(stage.blocks(of: ledger, at: 15, setting: typesetter, rowLimit: 4) { $0.spoken }.first)
        #expect(first.rows.first?.hasPrefix("we went") == true)
    }

    @Test("two late lines share the picture while they fit") func together() {
        var ledger = SpokenLedger()
        ledger.add(from: 10, to: 12, spoken: "this is the first of them", translation: nil, ready: 15)
        ledger.add(from: 12, to: 13, spoken: "and this is the second", translation: nil, ready: 15.2)
        #expect(blocks(ledger, at: 15.5).count == 2)
        let cramped = blocks(ledger, at: 15.5, rowLimit: 2)
        #expect(cramped.count == 1)
        #expect(cramped.first?.rows.first?.hasPrefix("and this") == true)
    }

    @Test("a masked word is measured as it is drawn") func written() {
        var ledger = SpokenLedger()
        ledger.add(from: 1, to: 2, spoken: "secret word", translation: nil, ready: 0)
        var stage = SubtitleStage()
        let shown = stage.blocks(of: ledger, at: 1, setting: typesetter, rowLimit: 2) { _ in "••• word" }
        #expect(shown.first?.rows == ["••• word"])
    }
}

@Suite("Room for subtitles") struct SubtitleRoomTests {
    @Test("a row holds eight full-width letters, however big the viewer likes them", arguments: [190.0, 343, 375, 1194])
    func rowsHoldWords(width: Double) {
        let type = SubtitleRoom.largestType(in: width)
        let typesetter = SubtitleTypesetter(width: width - 2 * type, rows: 2) { Double($0.count) * type }
        #expect(typesetter.pages(of: "聞こえますか？あの小さな音、", from: 0, to: 1).map(\.rows) == [["聞こえますか？", "あの小さな音、"]])
    }

    private let picture = CGRect(x: 0, y: 0, width: 800, height: 400)

    @Test("a card of chat takes its side") func card() {
        let trailing = SubtitleRoom.room(in: picture, clearOf: [CGRect(x: 540, y: 12, width: 248, height: 376)])
        #expect(trailing == CGRect(x: 0, y: 0, width: 540, height: 400))
        let leading = SubtitleRoom.room(in: picture, clearOf: [CGRect(x: 12, y: 12, width: 248, height: 376)])
        #expect(leading == CGRect(x: 260, y: 0, width: 540, height: 400))
    }

    @Test("a line of chat and the buttons take the foot") func foot() {
        let room = SubtitleRoom.room(in: picture, clearOf: [CGRect(x: 200, y: 350, width: 400, height: 38), CGRect(x: 0, y: 330, width: 800, height: 70)])
        #expect(room == CGRect(x: 0, y: 0, width: 800, height: 330))
    }

    @Test("something beside the picture, or something that leaves nothing, changes nothing") func ignored() {
        #expect(SubtitleRoom.room(in: picture, clearOf: [CGRect(x: 900, y: 0, width: 100, height: 400)]) == picture)
        #expect(SubtitleRoom.room(in: picture, clearOf: [CGRect(x: -10, y: -10, width: 900, height: 500)]) == picture)
    }

    @Test("The words stay under the middle of the picture beside a narrow column, and in the middle of the room beside a card") func centered() {
        let beside = CGRect(x: 0, y: 20, width: 867, height: 600)
        #expect(SubtitleRoom.centered(beside, on: 475.5) == CGRect(x: 84, y: 20, width: 783, height: 600))
        #expect(SubtitleRoom.centered(CGRect(x: 84, y: 0, width: 594, height: 400), on: 339) == CGRect(x: 84, y: 0, width: 510, height: 400))
        #expect(SubtitleRoom.centered(CGRect(x: 62, y: 0, width: 832, height: 400), on: 478) == CGRect(x: 62, y: 0, width: 832, height: 400))
        let card = CGRect(x: 0, y: 0, width: 555, height: 600)
        #expect(SubtitleRoom.centered(card, on: 475.5) == card)
        #expect(SubtitleRoom.centered(card, on: 900) == card)
    }

    @Test("The buttons in the middle step aside only for what covers them, the shorter way that fits") func stepsAside() {
        #expect(SubtitleRoom.step(of: 94 ... 132, clearOf: 97 ... 140, within: 52 ... 154) == -39)
        #expect(SubtitleRoom.step(of: 131 ... 169, clearOf: 89 ... 135, within: 52 ... 250) == 8)
        #expect(SubtitleRoom.step(of: 230 ... 268, clearOf: 400 ... 460, within: 52 ... 470) == 0)
        #expect(SubtitleRoom.step(of: 94 ... 132, clearOf: 80 ... 130, within: 52 ... 140) == -42)
        #expect(SubtitleRoom.step(of: 94 ... 132, clearOf: nil, within: 52 ... 140) == 0)
        #expect(SubtitleRoom.step(of: 63 ... 101, clearOf: nil, within: 0 ... 85) == -16)
        #expect(SubtitleRoom.step(of: 63 ... 101, clearOf: 70 ... 84, within: 0 ... 85) == -35)
        #expect(SubtitleRoom.step(of: 63 ... 101, clearOf: nil, within: 50 ... 85) == -13)
    }
}

@Suite("Masked speech") struct MaskedSpeechTests {
    private func masked(_ text: String, in language: String, muted: [String] = []) -> String {
        ContentFilter(userTerms: SpokenSlurs.terms(for: language) + muted, includeDefaultList: false).masking(text)
    }

    @Test("a slur is written as dots and the rest stays") func slur() {
        #expect(masked("He called him a faggot, twice!", in: "en-US") == "He called him a •••, twice!")
        #expect(masked("Faggots! No.", in: "en-US") == "•••! No.")
        #expect(masked("eres un maricón", in: "es-MX") == "eres un •••")
    }

    @Test("a slur in one language is a word in another") func languages() {
        #expect(masked("je suis en retard", in: "fr-FR") == "je suis en retard")
        #expect(masked("el coche negro", in: "es-ES") == "el coche negro")
        #expect(masked("matematikk er et fag", in: "nb") == "matematikk er et fag")
        #expect(masked("il est en retard, négro", in: "fr") == "il est en retard, •••")
    }

    @Test("a crime can be talked about") func crimes() {
        #expect(masked("they arrested the rapist", in: "en") == "they arrested the rapist")
    }

    @Test("the viewer's own muted words and phrases are masked") func muted() {
        #expect(masked("the final boss dies", in: "en", muted: ["boss"]) == "the final ••• dies")
        #expect(masked("the Final Boss dies", in: "en", muted: ["final boss"]) == "the ••• ••• dies")
        #expect(masked("finally a bossy one", in: "en", muted: ["final boss"]) == "finally a bossy one")
    }

    @Test("nothing to hide changes nothing") func empty() {
        #expect(ContentFilter(userTerms: [], includeDefaultList: false).masking("anything at all") == "anything at all")
    }
}

@Suite("A page that lights up word by word")
struct SubtitleBlockTests {
    private func lit(_ rows: [String], _ said: Double) -> Int {
        let block = SubtitleStage.Block(line: 0, rows: rows, said: said).byWord
        return Int((block.said * Double(rows.reduce(0) { $0 + $1.count })).rounded())
    }

    @Test("a word is lit whole as its first letter is said") func words() {
        #expect(lit(["one two three"], 0) == 0)
        #expect(lit(["one two three"], 0.05) == 3)
        #expect(lit(["one two three"], 0.2) == 3)
        #expect(lit(["one two three"], 0.36) == 7)
        #expect(lit(["one two three"], 0.99) == 13)
        #expect(lit(["one two three"], 1.4) == 13)
    }

    @Test("the second row waits for the first") func rows() {
        #expect(lit(["one two", "three"], 0.5) == 7)
        #expect(lit(["one two", "three"], 0.7) == 12)
    }

    @Test("Japanese lights up letter by letter") func unspaced() {
        #expect(lit(["うれしくて三つも買った"], 0.3) == 4)
        #expect(lit(["うれしくて三つも買った"], 0.4) == 5)
    }

    @Test("a page without letters is left alone") func empty() {
        #expect(SubtitleStage.Block(line: 0, rows: [], said: 0.4).byWord.said == 0.4)
    }
}
