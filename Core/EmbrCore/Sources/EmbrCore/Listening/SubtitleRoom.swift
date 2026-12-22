import Foundation

/// Where subtitles may stand on a picture that other things lie over: a card of chat at its side, a line of chat or the
/// player's buttons along its foot.
public nonisolated enum SubtitleRoom {
    /// A part narrower or lower than this holds no subtitle, so the thing that leaves only that is ignored.
    static let smallest = CGSize(width: 150, height: 40)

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
}
