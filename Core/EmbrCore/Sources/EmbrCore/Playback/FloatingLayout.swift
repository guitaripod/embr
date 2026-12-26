import Foundation

/// Where a stream's picture and its chat stand in the one picture that floats over other apps, in pixels. Every edge is
/// even, because video keeps one color for each two by two pixels.
public struct FloatingLayout: Equatable, Sendable {
    public enum Arrangement: String, Codable, CaseIterable, Sendable {
        case below
        case beside
        case pictureOnly
    }

    public struct Box: Equatable, Sendable {
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int
    }

    public let picture: Box
    public let chat: Box?

    public var width: Int { max(picture.x + picture.width, chat.map { $0.x + $0.width } ?? 0) }
    public var height: Int { max(picture.y + picture.height, chat.map { $0.y + $0.height } ?? 0) }

    /// What the chat under a picture takes at least, as a share of the width: a 16:9 picture and its chat make a square.
    private static let leastBelow = 0.4375
    /// What the chat beside a picture takes, as a share of the picture's height: half a 16:9 picture's width.
    private static let besideShare = 0.89
    /// A picture is between these shapes, whatever a stream says before it knows.
    private static let aspects = 0.4...3.0
    /// The most pixels a frame may have unless a device can do with fewer; a larger window shows them a little larger.
    public static let mostPixels = 1_000_000.0
    /// How many times wider than high a window opens, so that its least height, about 100 points on a phone and 140 on an
    /// iPad, asks for more width than there is.
    private static let openingShape = 5.0

    /// - Parameter aspect: the picture's width over its height.
    /// - Parameter width: the whole width in pixels.
    public init(_ arrangement: Arrangement, aspect: Double, width: Int, mostPixels: Double = Self.mostPixels) {
        let aspect = Self.sane(aspect), full = Double(max(width, 64))
        let shape = Self.shape(of: arrangement, aspect: aspect)
        let limited = min(full, (mostPixels * shape).squareRoot())
        switch Self.settled(arrangement, aspect: aspect) {
        case .pictureOnly:
            picture = Box(x: 0, y: 0, width: Self.even(limited), height: Self.even(limited / aspect))
            chat = nil
        case .below:
            let width = Self.even(limited), height = Self.even(limited / aspect)
            picture = Box(x: 0, y: 0, width: width, height: height)
            chat = Box(x: 0, y: height, width: width, height: max(Self.even(limited / shape) - height, 2))
        case .beside:
            let height = Self.even(limited / shape), width = Self.even(Double(height) * aspect)
            picture = Box(x: 0, y: 0, width: width, height: height)
            chat = Box(x: width, y: 0, width: max(Self.even(limited) - width, 2), height: height)
        }
    }

    /// The rows a window shows as it opens, a strip around its own middle, which stands still as the window grows to its
    /// whole height; nil where all of it is no higher than that.
    public var opening: Range<Int>? {
        let rows = Self.even(Double(width) / Self.openingShape)
        guard rows < height else { return nil }
        let top = min(Self.even(Double(height - rows) / 2), height - rows)
        return top..<top + rows
    }

    /// The whole picture's width over its height.
    public static func shape(of arrangement: Arrangement, aspect: Double) -> Double {
        let aspect = sane(aspect)
        return switch settled(arrangement, aspect: aspect) {
        case .pictureOnly: aspect
        case .beside: aspect + besideShare
        case .below: 1 / max(1 / aspect + leastBelow, 1)
        }
    }

    /// Under a picture higher than wide the chat would make a tower, so it goes beside it.
    private static func settled(_ arrangement: Arrangement, aspect: Double) -> Arrangement {
        arrangement == .below && aspect < 1 ? .beside : arrangement
    }

    private static func sane(_ aspect: Double) -> Double {
        guard aspect.isFinite, aspect > 0 else { return 16.0 / 9 }
        return min(max(aspect, aspects.lowerBound), aspects.upperBound)
    }

    private static func even(_ length: Double) -> Int {
        max(Int((length / 2).rounded()) * 2, 2)
    }

    /// How large the chat's points are in the window, where 1 is as large as in the app. A chat's usual 14 point letters
    /// are 10 points in the window iOS opens, and grow with it more slowly than it does, so a larger window also shows more.
    public static func chatScale(forWidth points: Double) -> Double {
        guard points > 0 else { return usualScale }
        return min(max(usualScale * pow(points / usualWidth, 0.4), 0.64), 1)
    }

    private static let usualScale = 0.72
    /// How wide the window opens on an iPhone, in points.
    private static let usualWidth = 212.0
}
