import Foundation

/// When a piece of video begins on the clock its encoder stamps it with, in seconds. Captions in a playlist are tied to
/// the picture by that clock and not by the program date.
public enum MediaStamp {
    /// The stamp at the front of a piece, read from as much of it as has arrived: an MPEG transport stream, or fragmented
    /// MP4 when `initialization` is given. Nil while the stamp has not arrived.
    public static func start(of piece: Data, initialization: Data?) -> Double? {
        let bytes = [UInt8](piece)
        if let initialization { return start(ofFragments: bytes[...], in: [UInt8](initialization)[...]) }
        return start(ofTransportStream: bytes)
    }

    private static let packetLength = 188
    private static let syncByte: UInt8 = 0x47
    private static let ticksPerSecond = 90_000.0

    /// The first presentation time stamp of a picture or of sound.
    private static func start(ofTransportStream bytes: [UInt8]) -> Double? {
        var at = 0
        while at + packetLength <= bytes.count {
            guard bytes[at] == syncByte else {
                at += 1
                continue
            }
            if let stamp = stamp(inPacket: bytes[at ..< at + packetLength]) { return stamp }
            at += packetLength
        }
        return nil
    }

    private static func stamp(inPacket packet: ArraySlice<UInt8>) -> Double? {
        let start = packet.startIndex
        guard packet[start + 1] & 0x40 != 0, packet[start + 3] & 0x10 != 0 else { return nil }
        let unit = packet.dropFirst(4 + (packet[start + 3] & 0x20 != 0 ? 1 + Int(packet[start + 4]) : 0))
        guard unit.count >= 14, unit.starts(with: [0, 0, 1]) else { return nil }
        let head = Array(unit.prefix(14))
        guard head[3] & 0xE0 == 0xC0 || head[3] & 0xF0 == 0xE0, head[7] & 0x80 != 0 else { return nil }
        let field = head[9...].map { UInt64($0) }
        let ticks = (field[0] >> 1 & 0x07) << 30 | field[1] << 22 | (field[2] >> 1) << 15 | field[3] << 7 | field[4] >> 1
        return Double(ticks) / ticksPerSecond
    }

    /// The decode time of the first fragment, in the time scale the initialization segment gives its track.
    private static func start(ofFragments bytes: ArraySlice<UInt8>, in initialization: ArraySlice<UInt8>) -> Double? {
        guard let track = MP4Boxes.first("traf", in: MP4Boxes.first("moof", in: bytes)),
              let id = MP4Boxes.first("tfhd", in: track).flatMap({ MP4Boxes.number(at: 4, length: 4, in: $0) }),
              let time = MP4Boxes.first("tfdt", in: track),
              let ticks = MP4Boxes.number(at: 4, length: isLong(time) ? 8 : 4, in: time),
              let scale = timeScale(ofTrack: id, in: initialization), scale > 0 else { return nil }
        return Double(ticks) / Double(scale)
    }

    private static func timeScale(ofTrack id: Int, in initialization: ArraySlice<UInt8>) -> Int? {
        for track in MP4Boxes.all("trak", in: MP4Boxes.first("moov", in: initialization)) {
            guard let header = MP4Boxes.first("tkhd", in: track), MP4Boxes.number(at: isLong(header) ? 20 : 12, length: 4, in: header) == id,
                  let media = MP4Boxes.first("mdhd", in: MP4Boxes.first("mdia", in: track)) else { continue }
            return MP4Boxes.number(at: isLong(media) ? 20 : 12, length: 4, in: media)
        }
        return nil
    }

    /// Whether a box states its times in 64 bits instead of 32.
    private static func isLong(_ box: ArraySlice<UInt8>) -> Bool { box.first == 1 }
}
