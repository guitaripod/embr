import Foundation

/// What a decoder has to know about a stream's AAC sound before it can read a frame of it.
public struct AACFormat: Sendable, Equatable {
    public static let samplesPerFrame = 1024

    public let sampleRate: Double
    public let channels: Int

    public init(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    /// How much sound one frame holds.
    public var frameSeconds: Double { Double(Self.samplesPerFrame) / sampleRate }

    private static let rates: [Double] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    /// The format an AudioSpecificConfig states (ISO 14496-3), or nil for one Twitch never sends.
    init?(audioSpecificConfig bytes: ArraySlice<UInt8>) {
        guard bytes.count >= 2 else { return nil }
        let first = bytes[bytes.startIndex], second = bytes[bytes.startIndex + 1]
        self.init(rateIndex: Int((first & 0x07) << 1 | second >> 7), channels: Int(second >> 3 & 0x0F))
    }

    init?(rateIndex: Int, channels: Int) {
        guard Self.rates.indices.contains(rateIndex), channels > 0 else { return nil }
        self.init(sampleRate: Self.rates[rateIndex], channels: channels)
    }
}

/// Takes the raw AAC frames out of a stream's sound while its bytes are still arriving, so a segment Twitch is still
/// writing can be heard tenths of a second after it was said. Twitch packs sound as an MPEG transport stream on most
/// channels and as fragmented MP4 on the ones that also send HEVC or AV1.
public enum SoundUnpacker: Sendable {
    case transportStream(TransportStreamSound)
    case fragmentedMP4(FragmentedMP4Sound)

    /// An unpacker for a playlist: fragmented MP4 when it names an initialization segment, whose bytes are given here.
    public init(initializationSegment: Data?) {
        if let initializationSegment {
            self = .fragmentedMP4(FragmentedMP4Sound(initializationSegment: initializationSegment))
        } else {
            self = .transportStream(TransportStreamSound())
        }
    }

    public var format: AACFormat? {
        switch self {
        case .transportStream(let sound): sound.format
        case .fragmentedMP4(let sound): sound.format
        }
    }

    /// The whole frames that `bytes` completes.
    public mutating func feed(_ bytes: Data) -> [Data] {
        switch self {
        case .transportStream(var sound):
            let frames = sound.feed(bytes)
            self = .transportStream(sound)
            return frames
        case .fragmentedMP4(var sound):
            let frames = sound.feed(bytes)
            self = .fragmentedMP4(sound)
            return frames
        }
    }

    /// Forgets a segment that ended or broke off midway, keeping what is known about the format.
    public mutating func startSegment() {
        switch self {
        case .transportStream(var sound):
            sound.startSegment()
            self = .transportStream(sound)
        case .fragmentedMP4(var sound):
            sound.startSegment()
            self = .fragmentedMP4(sound)
        }
    }
}
