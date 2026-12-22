import Foundation
import Testing
@testable import EmbrCore

@Suite("What was said, as a list") struct SaidListTests {
    /// A line every five seconds from 100 on, heard ten seconds ahead of the picture.
    private func ledger(_ count: Int = 12, translated: Bool = false) -> SpokenLedger {
        var ledger = SpokenLedger()
        for number in 0 ..< count {
            let from = 100 + Double(number) * 5
            ledger.add(from: from, to: from + 4, spoken: "línea \(number)", translation: translated ? "Line \(number)" : nil, ready: from - 10)
        }
        return ledger
    }

    @Test("a live list ends with the words on the picture") func live() {
        let list = SaidList(of: ledger(), picture: 122, until: 122)
        #expect(list.lines.map(\.from) == [100, 105, 110, 115, 120])
        #expect(list.current == list.lines.last?.id)
        #expect(SaidList(of: ledger(), picture: 124.8, until: 124.8).lines.last?.from == 125)
        #expect(SaidList(of: ledger(), picture: 90, until: 90).lines.isEmpty)
        #expect(SaidList(of: ledger(), picture: nil, until: -.infinity).lines.isEmpty)
    }

    @Test("lines that made no sense are taken back from where they began") func takesBack() {
        var ledger = ledger()
        ledger.removeLines(from: 120)
        #expect(ledger.lines.map(\.from) == [100, 105, 110, 115])
        #expect(!ledger.covers(122) && ledger.covers(117))
    }

    @Test("back in the stream it reads on up to the live moment") func behind() {
        let list = SaidList(of: ledger(), picture: 107, until: 141)
        #expect(list.lines.last?.from == 140)
        #expect(list.current == list.lines[1].id)
    }

    @Test("a past broadcast lists everything heard") func past() {
        let list = SaidList(of: ledger(), picture: 20, until: nil)
        #expect(list.lines.count == 12)
        #expect(list.current == nil)
    }

    @Test("a silence leaves the last line the one the picture is at") func silence() {
        let list = SaidList(of: ledger(3), picture: 500, until: 500)
        #expect(list.current == list.lines.last?.id)
    }

    @Test("a search looks in both languages, past case and accents") func search() {
        let list = SaidList(of: ledger(translated: true), picture: 200, until: 200)
        #expect(list.lines(with: "LINE 3") { $0.text }.map(\.from) == [115])
        #expect(list.lines(with: "linea 3") { $0.text }.map(\.from) == [115])
        #expect(list.lines(with: "  ") { $0.text }.count == 12)
        #expect(list.lines(with: "nothing of the kind") { $0.text }.isEmpty)
    }

    @Test("what is masked on screen is not found under its mask") func masked() {
        let list = SaidList(of: ledger(2), picture: 200, until: 200)
        #expect(list.lines(with: "línea") { _ in "•••" }.isEmpty)
    }
}
