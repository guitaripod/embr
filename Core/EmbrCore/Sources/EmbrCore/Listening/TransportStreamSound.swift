import Foundation

/// The AAC sound of an MPEG transport stream: finds the sound's packet id through the program tables, strips the packet
/// and PES headers, and cuts the ADTS frames apart.
public struct TransportStreamSound: Sendable {
    public private(set) var format: AACFormat?

    private static let packetLength = 188
    private static let syncByte: UInt8 = 0x47
    private static let adtsStreamType: UInt8 = 0x0F

    private var pending: [UInt8] = []
    private var sound: [UInt8] = []
    private var tableID: Int?
    private var soundID: Int?
    private var inPayload = false

    public init() {}

    mutating func startSegment() {
        pending.removeAll(keepingCapacity: true)
        sound.removeAll(keepingCapacity: true)
        inPayload = false
    }

    mutating func feed(_ bytes: Data) -> [Data] {
        pending.append(contentsOf: bytes)
        var at = 0
        while at + Self.packetLength <= pending.count {
            guard pending[at] == Self.syncByte else {
                at += 1
                continue
            }
            read(pending[at ..< at + Self.packetLength])
            at += Self.packetLength
        }
        pending.removeFirst(at)
        return cutFrames()
    }

    private mutating func read(_ packet: ArraySlice<UInt8>) {
        let start = packet.startIndex
        let id = Int(packet[start + 1] & 0x1F) << 8 | Int(packet[start + 2])
        let beginsUnit = packet[start + 1] & 0x40 != 0
        let hasPayload = packet[start + 3] & 0x10 != 0
        let hasAdaptation = packet[start + 3] & 0x20 != 0
        let skip = 4 + (hasAdaptation ? 1 + Int(packet[start + 4]) : 0)
        guard hasPayload, skip < Self.packetLength else { return }
        let payload = packet[(start + skip)...]
        if id == 0 {
            if beginsUnit { tableID = Self.programTableID(in: payload) ?? tableID }
        } else if id == tableID {
            if beginsUnit { soundID = Self.soundID(in: payload) ?? soundID }
        } else if id == soundID {
            append(payload, beginsUnit: beginsUnit)
        }
    }

    private mutating func append(_ payload: ArraySlice<UInt8>, beginsUnit: Bool) {
        guard beginsUnit else {
            if inPayload { sound.append(contentsOf: payload) }
            return
        }
        let start = payload.startIndex
        guard payload.count > 9, payload[start] == 0, payload[start + 1] == 0, payload[start + 2] == 1 else {
            inPayload = false
            return
        }
        inPayload = true
        sound.append(contentsOf: payload.dropFirst(9 + Int(payload[start + 8])))
    }

    /// A table section past its pointer field, or nil when it does not fit this packet.
    private static func section(of payload: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        guard let pointer = payload.first else { return nil }
        let section = payload.dropFirst(1 + Int(pointer))
        guard section.count > 3 else { return nil }
        let start = section.startIndex
        let length = Int(section[start + 1] & 0x0F) << 8 | Int(section[start + 2])
        guard length > 4, section.count >= 3 + length else { return nil }
        return section.prefix(3 + length - 4)
    }

    private static func programTableID(in payload: ArraySlice<UInt8>) -> Int? {
        guard let section = section(of: payload), section.count >= 12 else { return nil }
        let start = section.startIndex
        return Int(section[start + 10] & 0x1F) << 8 | Int(section[start + 11])
    }

    private static func soundID(in payload: ArraySlice<UInt8>) -> Int? {
        guard let section = section(of: payload), section.count >= 12 else { return nil }
        let start = section.startIndex
        var at = start + 12 + (Int(section[start + 10] & 0x0F) << 8 | Int(section[start + 11]))
        while at + 5 <= section.endIndex {
            let id = Int(section[at + 1] & 0x1F) << 8 | Int(section[at + 2])
            if section[at] == adtsStreamType { return id }
            at += 5 + (Int(section[at + 3] & 0x0F) << 8 | Int(section[at + 4]))
        }
        return nil
    }

    /// Cuts every whole ADTS frame off the front of the sound read so far, without its header.
    private mutating func cutFrames() -> [Data] {
        var frames: [Data] = []
        var at = 0
        while at + 7 <= sound.count {
            guard sound[at] == 0xFF, sound[at + 1] & 0xF6 == 0xF0 else {
                at += 1
                continue
            }
            let length = Int(sound[at + 3] & 0x03) << 11 | Int(sound[at + 4]) << 3 | Int(sound[at + 5] >> 5)
            let header = sound[at + 1] & 0x01 == 1 ? 7 : 9
            guard length > header else {
                at += 1
                continue
            }
            guard at + length <= sound.count else { break }
            if format == nil {
                format = AACFormat(
                    rateIndex: Int(sound[at + 2] >> 2 & 0x0F),
                    channels: Int(sound[at + 2] & 0x01) << 2 | Int(sound[at + 3] >> 6)
                )
            }
            frames.append(Data(sound[(at + header) ..< (at + length)]))
            at += length
        }
        sound.removeFirst(at)
        return frames
    }
}
