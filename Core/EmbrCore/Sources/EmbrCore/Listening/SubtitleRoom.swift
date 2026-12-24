import Foundation

/// Where subtitles may stand on a picture that other things lie over: a card of chat at its side, a line of chat or the
/// player's buttons along its foot.
public nonisolated enum SubtitleRoom {
    /// A part narrower or lower than this holds no subtitle, so the thing that leaves only that is ignored.
    static let smallest = CGSize(width: 150, height: 40)
    /// Kept between a subtitle and the buttons that step aside for it.
    static let gap: CGFloat = 4
    /// The letters a row holds at least: full-width ones as in Japanese, about twice as many Latin ones.
    static let rowLetters: CGFloat = 8

    /// The biggest type of which a row in a room this wide still holds a few words, with a letter's space at both ends.
    /// Bigger letters, as the largest size beside a card of chat on a small phone would have them, leave pages of a word or
    /// two that are gone before they are read.
    public static func largestType(in width: CGFloat) -> CGFloat {
        width / (rowLetters + 2)
    }

    /// The part of `picture` left once each obstacle has taken the side it lies on: of the four ways to stay clear of
    /// one, the one that keeps most of the picture.
    public static func room(in picture: CGRect, clearOf obstacles: [CGRect]) -> CGRect {
        obstacles.reduce(picture) { room, obstacle in
            let covered = room.intersection(obstacle)
            guard !covered.isNull, covered.width > 0, covered.height > 0 else { return room }
            let parts = [
                CGRect(x: room.minX, y: room.minY, width: covered.minX - room.minX, height: room.height),
                CGRect(x: covered.maxX, y: room.minY, width: room.maxX - covered.maxX, height: room.height),
                CGRect(x: room.minX, y: room.minY, width: room.width, height: covered.minY - room.minY),
                CGRect(x: room.minX, y: covered.maxY, width: room.width, height: room.maxY - covered.maxY)
            ].filter { $0.width >= smallest.width && $0.height >= smallest.height }
            return parts.max { $0.width * $0.height < $1.width * $1.height } ?? room
        }
    }

    /// `room` cut down to what lies evenly about the middle of the picture, so that a column of buttons at one side of a
    /// folding phone does not move the words out of the middle. A room that would lose more than a fifth of its width, as
    /// beside a card of chat, stays as it is.
    public static func centered(_ room: CGRect, on middle: CGFloat) -> CGRect {
        let half = min(middle - room.minX, room.maxX - middle)
        guard half * 2 >= room.width * 0.8 else { return room }
        return CGRect(x: middle - half, y: room.minY, width: half * 2, height: room.height)
    }

    /// How far the buttons in the middle of the picture step up or down. On a picture whose free part ends above their foot
    /// they rest on its end, and from there they stay clear of what is written over them, the shorter way if both fit into
    /// the free part. Where neither fits they go up as far as they can.
    public static func step(of buttons: ClosedRange<CGFloat>, clearOf written: ClosedRange<CGFloat>?, within free: ClosedRange<CGFloat>) -> CGFloat {
        let rest = min(0, max(free.upperBound - buttons.upperBound, free.lowerBound - buttons.lowerBound))
        let top = buttons.lowerBound + rest, foot = buttons.upperBound + rest
        guard let written, written.lowerBound < foot, written.upperBound > top else { return rest }
        let up = written.lowerBound - gap - foot, down = written.upperBound + gap - top
        let ways = [up, down].filter { top + $0 >= free.lowerBound && foot + $0 <= free.upperBound }
        return rest + (ways.min { abs($0) < abs($1) } ?? min(0, max(up, free.lowerBound - top)))
    }
}
