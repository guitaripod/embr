import Foundation
import Testing
@testable import EmbrCore

@Suite("PanelArrangement")
struct PanelArrangementTests {
    private func picture(_ ratio: Double = 1) -> PanelArrangement.Panel { .init(pictureRatio: ratio, hasWords: false) }
    private let words = PanelArrangement.Panel(pictureRatio: 0.3, hasWords: true)

    @Test("A phone gets two columns, an iPad as many as read well")
    func columnCounts() {
        #expect(PanelArrangement.columnCount(width: 343, spacing: 12) == 2)
        #expect(PanelArrangement.columnCount(width: 388, spacing: 12) == 2)
        #expect(PanelArrangement.columnCount(width: 712, spacing: 12) == 2)
        #expect(PanelArrangement.columnCount(width: 848, spacing: 12) == 3)
    }

    @Test("Pictures go to the shortest column, in the streamer's order")
    func shortestColumn() {
        let bands = PanelArrangement.bands([picture(2), picture(0.3), picture(0.3), picture()], width: 388, spacing: 12, columns: 2)
        #expect(bands == [.columns([[0], [1, 2, 3]])])
    }

    @Test("On a phone words take the whole width and a picture alone does too")
    func wordsSpan() {
        let bands = PanelArrangement.bands([picture(), words, picture(), picture()], width: 388, spacing: 12, columns: 2)
        #expect(bands == [.spanning(0), .spanning(1), .columns([[2], [3]])])
    }

    @Test("Words stay in a column that is wide enough to read")
    func wordsInWideColumns() {
        let bands = PanelArrangement.bands([words, words, words], width: 848, spacing: 12, columns: 3)
        #expect(bands == [.columns([[0], [1], [2]])])
    }

    @Test("One column stacks everything, and no panels make no bands")
    func edges() {
        #expect(PanelArrangement.bands([picture(), words], width: 388, spacing: 12, columns: 1) == [.spanning(0), .spanning(1)])
        #expect(PanelArrangement.bands([], width: 388, spacing: 12, columns: 2).isEmpty)
        #expect(PanelArrangement.bands([], width: 848, spacing: 12, columns: 3).isEmpty)
    }

    @Test("Every panel stands exactly once, each column in order", arguments: 0..<200)
    func everyPanelOnce(seed: Int) {
        var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1
        func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        let panels = (0..<Int(next() % 21)).map { _ in
            PanelArrangement.Panel(pictureRatio: Double(next() % 200) / 100, hasWords: next() % 3 == 0)
        }
        let width = Double(280 + next() % 700)
        let columns = PanelArrangement.columnCount(width: width, spacing: 12)
        var seen: [Int] = []
        for band in PanelArrangement.bands(panels, width: width, spacing: 12, columns: columns) {
            switch band {
            case let .spanning(index): seen.append(index)
            case let .columns(columns):
                for column in columns { #expect(column == column.sorted()) }
                seen += columns.flatMap(\.self).sorted()
            }
        }
        #expect(seen == Array(panels.indices))
    }
}
