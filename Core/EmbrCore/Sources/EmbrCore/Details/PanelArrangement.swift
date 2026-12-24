import Foundation

/// Where a streamer's About panels stand: pictures side by side in columns, each going to the shortest one so far, and
/// a panel with words across the whole width when a column is too narrow to read them in. The streamer's order holds
/// from top to bottom.
public nonisolated enum PanelArrangement {
    public struct Panel: Sendable, Equatable {
        /// The height a panel's picture takes over its width, zero without one.
        public let pictureRatio: Double
        public let hasWords: Bool

        public init(pictureRatio: Double, hasWords: Bool) {
            self.pictureRatio = pictureRatio
            self.hasWords = hasWords
        }
    }

    public enum Band: Sendable, Equatable {
        /// One panel across the whole width.
        case spanning(Int)
        /// Columns of panels, each from top to bottom.
        case columns([[Int]])
    }

    /// The narrowest column words read well in, and about the width Twitch draws a panel at.
    public static let readableWidth: Double = 260

    /// How many columns fit: as many as are readable, and two for pictures in anything narrower.
    public static func columnCount(width: Double, spacing: Double) -> Int {
        max(2, Int((width + spacing) / (readableWidth + spacing)))
    }

    public static func columnWidth(width: Double, spacing: Double, columns: Int) -> Double {
        (width - spacing * Double(columns - 1)) / Double(max(columns, 1))
    }

    /// The bands from top to bottom. `caption` is the room under a picture for where it leads, over the column's width.
    public static func bands(_ panels: [Panel], width: Double, spacing: Double, columns: Int, caption: Double = 0.2) -> [Band] {
        guard columns > 1 else { return panels.indices.map { .spanning($0) } }
        if columnWidth(width: width, spacing: spacing, columns: columns) >= readableWidth {
            return panels.isEmpty ? [] : [.columns(balanced(Array(panels.indices), of: panels, columns: columns, caption: caption))]
        }
        var bands: [Band] = []
        var run: [Int] = []
        func closeRun() {
            if run.count == 1 {
                bands.append(.spanning(run[0]))
            } else if !run.isEmpty {
                bands.append(.columns(balanced(run, of: panels, columns: columns, caption: caption)))
            }
            run = []
        }
        for index in panels.indices {
            if panels[index].hasWords {
                closeRun()
                bands.append(.spanning(index))
            } else {
                run.append(index)
            }
        }
        closeRun()
        return bands
    }

    private static func balanced(_ indices: [Int], of panels: [Panel], columns: Int, caption: Double) -> [[Int]] {
        var result = [[Int]](repeating: [], count: columns)
        var heights = [Double](repeating: 0, count: columns)
        for index in indices {
            let shortest = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            result[shortest].append(index)
            heights[shortest] += panels[index].pictureRatio + caption + (panels[index].hasWords ? 0.5 : 0)
        }
        return result
    }
}
