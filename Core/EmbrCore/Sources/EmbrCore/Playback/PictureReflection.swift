import Foundation

/// A small blurred picture of what stands just under a player's top edge, upside down, for the strip above the player: the
/// colors nearest the edge are the stream's own there, so the two run into each other, and toward the top bright ones are
/// held back so that white letters stay readable on them.
///
/// It is a grid of a few hundred cells that the screen stretches over the strip. The stream's frames are read into it one
/// after another and it follows them softly.
public struct PictureReflection: Sendable {
    /// Four bytes a pixel, blue first, as a frame of the stream comes.
    public struct Frame {
        public let bytes: UnsafeRawBufferPointer
        public let width: Int
        public let height: Int
        public let bytesPerRow: Int

        public init(bytes: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int) {
            self.bytes = bytes
            self.width = width
            self.height = height
            self.bytesPerRow = bytesPerRow
        }
    }

    /// Where the stream's picture stands, told in widths of the strip and from the player's top edge down. A stream of
    /// another shape than the player leaves black beside it or over it, which is reflected too.
    public struct Place: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public static let columns = 64
    /// How far a color spreads, in cells.
    static let blur = 2.4
    /// The brightest a cell gets where letters stand on it, and at the player's edge.
    static let brightestUnderLetters: Float = 0.42
    static let brightestAtEdge: Float = 0.9
    /// How far down the strip letters stand.
    static let lettersEnd: Float = 0.72
    /// How dark the top of the strip is drawn over.
    static let shade: Float = 0.3
    private static let settled: Float = 0.002

    public let rows: Int
    private var target: [SIMD3<Float>]
    private var shown: [SIMD3<Float>]
    private var hasShown = false
    private let kernel: [Float]

    /// - Parameter shape: the strip's height for each of its widths.
    public init(shape: Double) {
        rows = max(2, min(Self.columns, Int((shape * Double(Self.columns)).rounded())))
        target = Array(repeating: .zero, count: rows * Self.columns)
        shown = target
        let reach = Int((Self.blur * 2.5).rounded(.up))
        let weights = (-reach...reach).map { Float(exp(-Double($0 * $0) / (2 * Self.blur * Self.blur))) }
        let sum = weights.reduce(0, +)
        kernel = weights.map { $0 / sum }
    }

    /// Reads a new frame to follow.
    public mutating func follow(_ frame: Frame, at place: Place) {
        guard frame.width > 0, frame.height > 0, place.width > 0, place.height > 0,
              frame.bytes.count >= frame.bytesPerRow * (frame.height - 1) + frame.width * 4 else { return goDark() }
        let cell = 1 / Double(Self.columns)
        for row in 0..<rows {
            let depth = Double(rows - 1 - row) * cell
            let top = (depth - place.y) / place.height, bottom = (depth + cell - place.y) / place.height
            for column in 0..<Self.columns {
                let left = (Double(column) * cell - place.x) / place.width, right = left + cell / place.width
                target[row * Self.columns + column] = Self.mean(of: frame, left: left, top: top, right: right, bottom: bottom)
            }
        }
        target = blurred(target)
    }

    /// There is no picture under the edge.
    public mutating func goDark() {
        for index in target.indices { target[index] = .zero }
    }

    /// Moves what is shown toward the last frame by `share`, all the way the first time. False once there is nothing left
    /// to move.
    public mutating func step(by share: Float) -> Bool {
        guard hasShown else {
            hasShown = true
            shown = target
            return true
        }
        var farthest: Float = 0
        for index in shown.indices {
            let way = target[index] - shown[index]
            farthest = max(farthest, abs(way.x), abs(way.y), abs(way.z))
            shown[index] += way * share
        }
        return farthest > Self.settled
    }

    /// The strip as it stands, four bytes a cell, blue first.
    public func pixels() -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(shown.count * 4)
        for row in 0..<rows {
            let down = (Float(row) + 0.5) / Float(rows)
            for column in 0..<Self.columns {
                let color = Self.toned(shown[row * Self.columns + column], down: down)
                bytes.append(UInt8(color.x * 255 + 0.5))
                bytes.append(UInt8(color.y * 255 + 0.5))
                bytes.append(UInt8(color.z * 255 + 0.5))
                bytes.append(255)
            }
        }
        return bytes
    }

    /// A color as it is drawn `down` the strip, 0 at its top and 1 at the player's edge.
    static func toned(_ color: SIMD3<Float>, down: Float) -> SIMD3<Float> {
        let edge = max(0, (down - lettersEnd) / (1 - lettersEnd))
        let brightest = brightestUnderLetters + (brightestAtEdge - brightestUnderLetters) * edge * edge
        let light = brightness(color)
        let held = light > 0 ? heldBack(light, to: brightest) / light : 1
        let shaded = color * held * (1 - shade * (1 - down))
        return shaded.clamped(lowerBound: .zero, upperBound: .one)
    }

    /// Leaves what is darker than half of `brightest` as it is and bends the rest so that it never passes it.
    private static func heldBack(_ light: Float, to brightest: Float) -> Float {
        let knee = brightest / 2
        guard light > knee else { return light }
        let over = (light - knee) / knee
        return knee + knee * over / (1 + over)
    }

    static func brightness(_ color: SIMD3<Float>) -> Float {
        color.x * 0.0722 + color.y * 0.7152 + color.z * 0.2126
    }

    /// The mean color of a part of the frame, told in its widths and heights; what lies outside it is black.
    private static func mean(of frame: Frame, left: Double, top: Double, right: Double, bottom: Double) -> SIMD3<Float> {
        guard right > 0, left < 1, bottom > 0, top < 1 else { return .zero }
        let columns = span(from: left, to: right, of: frame.width), rows = span(from: top, to: bottom, of: frame.height)
        var sum = SIMD3<Float>.zero
        for y in rows {
            for x in columns {
                let at = y * frame.bytesPerRow + x * 4
                sum += SIMD3(Float(frame.bytes[at]), Float(frame.bytes[at + 1]), Float(frame.bytes[at + 2]))
            }
        }
        return sum / (Float(rows.count * columns.count) * 255)
    }

    /// The pixels between two shares of `length`, always at least one.
    private static func span(from start: Double, to end: Double, of length: Int) -> Range<Int> {
        let first = min(length - 1, max(0, Int((start * Double(length)).rounded(.down))))
        let last = min(length, max(first + 1, Int((end * Double(length)).rounded(.up))))
        return first..<last
    }

    private func blurred(_ cells: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let reach = kernel.count / 2, columns = Self.columns
        var across = cells, down = cells
        for row in 0..<rows {
            for column in 0..<columns {
                var sum = SIMD3<Float>.zero
                for step in -reach...reach {
                    sum += cells[row * columns + min(columns - 1, max(0, column + step))] * kernel[step + reach]
                }
                across[row * columns + column] = sum
            }
        }
        for row in 0..<rows {
            for column in 0..<columns {
                var sum = SIMD3<Float>.zero
                for step in -reach...reach {
                    sum += across[turned(row + step) * columns + column] * kernel[step + reach]
                }
                down[row * columns + column] = sum
            }
        }
        return down
    }

    /// The player's edge is a mirror, so the rows past it are the ones before it again; past the top the last one goes on.
    private func turned(_ row: Int) -> Int {
        max(0, row < rows ? row : 2 * rows - 1 - row)
    }
}
