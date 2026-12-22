import Foundation

/// The AAC sound of a fragmented MP4 playlist. The initialization segment states the format; every media segment is a
/// row of `moof` and `mdat` pairs of about a tenth of a second each, whose frame sizes the `moof` lists.
public struct FragmentedMP4Sound: Sendable {
    public private(set) var format: AACFormat?

    private var pending: [UInt8] = []
    private var sizes: [Int] = []
    private let defaultSize: Int

    public init(initializationSegment: Data) {
        let bytes = [UInt8](initializationSegment)
        format = Self.format(in: bytes[...])
        defaultSize = MP4Boxes.first("trex", in: MP4Boxes.first("mvex", in: MP4Boxes.first("moov", in: bytes[...])))
            .flatMap { $0.count >= 20 ? MP4Boxes.number($0.dropFirst(16).prefix(4)) : nil } ?? 0
    }

    mutating func startSegment() {
        pending.removeAll(keepingCapacity: true)
        sizes = []
    }

    mutating func feed(_ bytes: Data) -> [Data] {
        pending.append(contentsOf: bytes)
        var frames: [Data] = []
        var at = 0
        while let (kind, body, end) = MP4Boxes.next(in: pending[at...]) {
            if kind == "moof" {
                sizes = frameSizes(in: body)
            } else if kind == "mdat" {
                frames += cut(body)
                sizes = []
            }
            at = end
        }
        pending.removeFirst(at)
        return frames
    }

    private func cut(_ body: ArraySlice<UInt8>) -> [Data] {
        var at = body.startIndex
        return sizes.compactMap { size in
            guard size > 0, at + size <= body.endIndex else { return nil }
            defer { at += size }
            return Data(body[at ..< at + size])
        }
    }

    /// The byte count of every frame a `moof` announces, from its `trun`, or the defaults its `tfhd` or the
    /// initialization segment states.
    private func frameSizes(in moof: ArraySlice<UInt8>) -> [Int] {
        guard let track = MP4Boxes.first("traf", in: moof), let run = MP4Boxes.first("trun", in: track), run.count >= 8 else { return [] }
        let start = run.startIndex
        let flags = MP4Boxes.number(run[(start + 1) ..< (start + 4)])
        let count = MP4Boxes.number(run[(start + 4) ..< (start + 8)])
        var at = start + 8 + (flags & 0x1 != 0 ? 4 : 0) + (flags & 0x4 != 0 ? 4 : 0)
        guard flags & 0x200 != 0 else { return Array(repeating: trackDefault(in: track), count: min(count, 4096)) }
        let before = flags & 0x100 != 0 ? 4 : 0
        let row = before + 4 + (flags & 0x400 != 0 ? 4 : 0) + (flags & 0x800 != 0 ? 4 : 0)
        var sizes: [Int] = []
        while sizes.count < count, at + row <= run.endIndex {
            sizes.append(MP4Boxes.number(run[(at + before) ..< (at + before + 4)]))
            at += row
        }
        return sizes
    }

    private func trackDefault(in track: ArraySlice<UInt8>) -> Int {
        guard let header = MP4Boxes.first("tfhd", in: track), header.count >= 8 else { return defaultSize }
        let flags = MP4Boxes.number(header.dropFirst().prefix(3))
        guard flags & 0x10 != 0 else { return defaultSize }
        let skip = 8 + (flags & 0x1 != 0 ? 8 : 0) + (flags & 0x2 != 0 ? 4 : 0) + (flags & 0x8 != 0 ? 4 : 0)
        guard header.count >= skip + 4 else { return defaultSize }
        return MP4Boxes.number(header.dropFirst(skip).prefix(4))
    }

    private static func format(in bytes: ArraySlice<UInt8>) -> AACFormat? {
        let table = ["trak", "mdia", "minf", "stbl", "stsd"].reduce(MP4Boxes.first("moov", in: bytes)) { MP4Boxes.first($1, in: $0) }
        guard let entry = MP4Boxes.first("mp4a", in: table?.dropFirst(8)), let descriptor = MP4Boxes.first("esds", in: entry.dropFirst(28)) else { return nil }
        return decoderConfig(in: descriptor.dropFirst(4)).flatMap(AACFormat.init(audioSpecificConfig:))
    }

    /// A descriptor writes its length in four bytes at most.
    private static let mostLengthBytes = 4

    /// Walks an `esds` box's nested descriptors to the DecoderSpecificInfo (tag 5), which holds the AudioSpecificConfig.
    private static func decoderConfig(in descriptors: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        var at = descriptors.startIndex
        while at < descriptors.endIndex {
            let tag = descriptors[at]
            at += 1
            var length = 0
            for _ in 0 ..< mostLengthBytes where at < descriptors.endIndex {
                let byte = descriptors[at]
                at += 1
                length = length << 7 | Int(byte & 0x7F)
                if byte & 0x80 == 0 { break }
            }
            switch tag {
            case 0x03: at += 3
            case 0x04: at += 13
            case 0x05: return at + length <= descriptors.endIndex ? descriptors[at ..< at + length] : nil
            default: at += length
            }
        }
        return nil
    }
}
