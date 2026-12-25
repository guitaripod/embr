import Foundation
import Testing
@testable import EmbrCore

@Suite("PictureReflection")
struct PictureReflectionTests {
    private static let whole = PictureReflection.Place(x: 0, y: 0, width: 1, height: 9.0 / 16)

    /// Reads a frame painted by `color`, which gets how far across and down a pixel stands, and gives the strip's cells.
    private func strip(shape: Double = 0.15, place: PictureReflection.Place = whole, color: (Double, Double) -> (UInt8, UInt8, UInt8)) -> [[UInt8]] {
        var reflection = PictureReflection(shape: shape)
        follow(&reflection, place: place, color: color)
        _ = reflection.step(by: 1)
        return cells(of: reflection)
    }

    private func follow(_ reflection: inout PictureReflection, place: PictureReflection.Place = whole, color: (Double, Double) -> (UInt8, UInt8, UInt8)) {
        let width = 192, height = 108, stride = width * 4 + 32
        var bytes = [UInt8](repeating: 0, count: stride * height)
        for y in 0..<height {
            for x in 0..<width {
                let (red, green, blue) = color(Double(x) / Double(width), Double(y) / Double(height))
                bytes.replaceSubrange(y * stride + x * 4..<y * stride + x * 4 + 4, with: [blue, green, red, 255])
            }
        }
        bytes.withUnsafeBytes { reflection.follow(.init(bytes: $0, width: width, height: height, bytesPerRow: stride), at: place) }
    }

    private func cells(of reflection: PictureReflection) -> [[UInt8]] {
        let bytes = reflection.pixels()
        return stride(from: 0, to: bytes.count, by: 4).map { Array(bytes[$0..<$0 + 4]) }
    }

    private func cell(_ cells: [[UInt8]], column: Int, row: Int) -> [UInt8] {
        cells[row * PictureReflection.columns + column]
    }

    @Test func isAsLargeAsTheStrip() {
        #expect(PictureReflection(shape: 59.0 / 393).rows == 10)
        #expect(PictureReflection(shape: 0).rows == 2)
        #expect(strip { _, _ in (0, 0, 0) }.count == 10 * 64)
    }

    /// Left stays left, and what stands at the picture's top is nearest to it in the strip.
    @Test func turnsThePictureOverItsTopEdge() {
        let sides = strip { across, _ in across < 0.5 ? (120, 0, 0) : (0, 0, 120) }
        #expect(cell(sides, column: 4, row: 9)[2] > 90 && cell(sides, column: 4, row: 9)[0] < 10)
        #expect(cell(sides, column: 60, row: 9)[0] > 90 && cell(sides, column: 60, row: 9)[2] < 10)
        let bands = strip(shape: 0.4) { _, down in down < 0.3 ? (0, 90, 0) : (90, 0, 0) }
        #expect(cell(bands, column: 30, row: 25)[1] > 80 && cell(bands, column: 30, row: 25)[2] < 5)
        #expect(cell(bands, column: 30, row: 1)[2] > 50 && cell(bands, column: 30, row: 1)[1] < 5)
    }

    /// At the edge a picture of one color goes on in the same color.
    @Test func meetsThePictureInItsOwnColor() {
        let last = cell(strip { _, _ in (60, 40, 80) }, column: 32, row: 9)
        #expect(abs(Int(last[2]) - 60) <= 3 && abs(Int(last[1]) - 40) <= 3 && abs(Int(last[0]) - 80) <= 3)
    }

    /// White letters keep 4.5:1 over the brightest stream wherever the clock and the battery stand.
    @Test(arguments: [(255, 255, 255), (255, 255, 0), (0, 255, 255), (0, 255, 0)] as [(UInt8, UInt8, UInt8)])
    func lettersStayReadable(color: (UInt8, UInt8, UInt8)) {
        let cells = strip { _, _ in color }
        for row in 0..<7 {
            let cell = cell(cells, column: 20, row: row)
            #expect(1.05 / (luminance(cell) + 0.05) >= 4.5, "row \(row): \(cell)")
        }
    }

    private func luminance(_ cell: [UInt8]) -> Double {
        let light = cell.prefix(3).map { byte -> Double in
            let value = Double(byte) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return light[0] * 0.0722 + light[1] * 0.7152 + light[2] * 0.2126
    }

    @Test func blackBarsAreReflectedToo() {
        let over = strip(place: .init(x: 0, y: 0.2, width: 1, height: 0.2)) { _, _ in (200, 200, 200) }
        #expect(over.allSatisfy { $0[0] == 0 && $0[1] == 0 && $0[2] == 0 })
        let beside = strip(place: .init(x: 0.34, y: 0, width: 0.32, height: 9.0 / 16)) { _, _ in (100, 100, 100) }
        #expect(cell(beside, column: 5, row: 9)[1] == 0 && cell(beside, column: 32, row: 9)[1] > 80)
    }

    @Test func followsSoftlyAndComesToRest() {
        var reflection = PictureReflection(shape: 0.15)
        follow(&reflection) { _, _ in (0, 0, 0) }
        _ = reflection.step(by: 0.3)
        follow(&reflection) { _, _ in (100, 100, 100) }
        let hasMoreToMove = reflection.step(by: 0.3)
        #expect(hasMoreToMove)
        #expect((20...40).contains(cell(cells(of: reflection), column: 32, row: 9)[1]))
        var steps = 0
        while reflection.step(by: 0.3), steps < 100 { steps += 1 }
        #expect((5...30).contains(steps))
        reflection.goDark()
        while reflection.step(by: 0.3) {}
        #expect(cells(of: reflection).allSatisfy { $0[1] <= 1 })
    }

    @Test func aFrameThatIsShorterThanItSaysIsNoPicture() {
        var reflection = PictureReflection(shape: 0.15)
        [UInt8](repeating: 200, count: 100).withUnsafeBytes {
            reflection.follow(.init(bytes: $0, width: 192, height: 108, bytesPerRow: 768), at: Self.whole)
        }
        _ = reflection.step(by: 1)
        #expect(cells(of: reflection).allSatisfy { $0[1] == 0 })
    }
}
