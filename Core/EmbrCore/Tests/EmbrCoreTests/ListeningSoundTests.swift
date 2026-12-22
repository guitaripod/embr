import Foundation
import Testing
@testable import EmbrCore

/// The unpackers read one tone of mine packed three ways: as bare ADTS frames, as a transport stream and as fragmented
/// MP4, so all three have to give the same frames.
@Suite("Listening: sound out of its packaging")
struct ListeningSoundTests {
    private static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/Sound/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    /// Cuts a bare ADTS file by its own lengths.
    private static func bareFrames() throws -> [Data] {
        let bytes = [UInt8](try fixture("tone.aac"))
        var frames: [Data] = []
        var at = 0
        while at + 7 <= bytes.count {
            let length = Int(bytes[at + 3] & 0x03) << 11 | Int(bytes[at + 4]) << 3 | Int(bytes[at + 5] >> 5)
            frames.append(Data(bytes[(at + 7) ..< (at + length)]))
            at += length
        }
        return frames
    }

    private static func feed(_ data: Data, to unpacker: inout SoundUnpacker, in step: Int) -> [Data] {
        stride(from: 0, to: data.count, by: step).flatMap { start in
            unpacker.feed(data.subdata(in: start ..< min(start + step, data.count)))
        }
    }

    @Test("A transport stream gives its AAC frames, however its bytes arrive", arguments: [1, 7, 187, 188, 189, 1000, 100_000])
    func transportStream(step: Int) throws {
        var unpacker = SoundUnpacker(initializationSegment: nil)
        let frames = Self.feed(try Self.fixture("tone.ts"), to: &unpacker, in: step)
        #expect(frames == (try Self.bareFrames()))
        #expect(unpacker.format == AACFormat(sampleRate: 48000, channels: 2))
    }

    @Test("Fragmented MP4 gives the same frames, however its bytes arrive", arguments: [1, 7, 100, 1000, 100_000])
    func fragmentedMP4(step: Int) throws {
        var unpacker = SoundUnpacker(initializationSegment: try Self.fixture("tone-init.mp4"))
        #expect(unpacker.format == AACFormat(sampleRate: 48000, channels: 2))
        #expect(Self.feed(try Self.fixture("tone.m4s"), to: &unpacker, in: step) == (try Self.bareFrames()))
    }

    @Test("Frames come out before a segment is whole")
    func early() throws {
        let stream = try Self.fixture("tone.ts"), packed = try Self.fixture("tone.m4s")
        var first = SoundUnpacker(initializationSegment: nil)
        var second = SoundUnpacker(initializationSegment: try Self.fixture("tone-init.mp4"))
        #expect(first.feed(stream.prefix(stream.count / 2)).count > 5)
        #expect(second.feed(packed.prefix(packed.count / 2)).count > 5)
    }

    @Test("A segment that broke off leaves nothing behind in the next one")
    func brokenSegment() throws {
        let whole = try Self.bareFrames()
        let stream = try Self.fixture("tone.ts"), packed = try Self.fixture("tone.m4s")
        var first = SoundUnpacker(initializationSegment: nil)
        var second = SoundUnpacker(initializationSegment: try Self.fixture("tone-init.mp4"))
        for cut in stride(from: 50, to: 5000, by: 333) {
            _ = first.feed(stream.prefix(cut))
            first.startSegment()
            #expect(first.feed(stream) == whole)
            first.startSegment()
            _ = second.feed(packed.prefix(cut))
            second.startSegment()
            #expect(second.feed(packed) == whole)
            second.startSegment()
        }
    }

    @Test("A descriptor that claims to go on forever is given up")
    func endlessDescriptor() throws {
        var bytes = [UInt8](try Self.fixture("tone-init.mp4"))
        let name = Array("esds".utf8)
        let box = try #require(bytes.indices.first { bytes[$0...].starts(with: name) })
        bytes.replaceSubrange(box + 8 ..< box + 18, with: [0x06] + [UInt8](repeating: 0xFF, count: 8) + [0x7F])
        #expect(SoundUnpacker(initializationSegment: Data(bytes)).format == nil)
    }

    @Test("Damaged bytes never bring the app down")
    func damage() throws {
        var random = SeededGenerator(seed: 41)
        let stream = [UInt8](try Self.fixture("tone.ts")), packed = [UInt8](try Self.fixture("tone.m4s"))
        let start = [UInt8](try Self.fixture("tone-init.mp4"))
        for round in 0 ..< 600 {
            func damaged(_ bytes: [UInt8]) -> Data {
                var bytes = bytes
                for _ in 0 ..< Int.random(in: 1 ... 40, using: &random) {
                    bytes[Int.random(in: bytes.indices, using: &random)] = UInt8.random(in: 0 ... 255, using: &random)
                }
                return Data(bytes)
            }
            var first = SoundUnpacker(initializationSegment: nil)
            var second = SoundUnpacker(initializationSegment: round.isMultiple(of: 2) ? damaged(start) : Data(start))
            let step = Int.random(in: 1 ... 3000, using: &random)
            _ = Self.feed(damaged(stream), to: &first, in: step)
            _ = Self.feed(damaged(packed), to: &second, in: step)
        }
        for _ in 0 ..< 200 {
            let noise = Data((0 ..< 2000).map { _ in UInt8.random(in: 0 ... 255, using: &random) })
            var first = SoundUnpacker(initializationSegment: nil), second = SoundUnpacker(initializationSegment: noise)
            _ = first.feed(noise)
            _ = second.feed(noise)
        }
    }
}
