import AVFoundation
import EmbrCore

/// Turns a stream's AAC frames into the plain sound a speech engine asks for: one channel at its own rate.
nonisolated final class SoundDecoder {
    let format: AACFormat
    private let source: AVAudioFormat
    private let decoded: AVAudioFormat
    private let output: AVAudioFormat
    private let decoder: AVAudioConverter
    private let resampler: AVAudioConverter

    init?(from format: AACFormat, to output: AVAudioFormat) {
        var description = AudioStreamBasicDescription(
            mSampleRate: format.sampleRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(AACFormat.samplesPerFrame), mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(format.channels), mBitsPerChannel: 0, mReserved: 0
        )
        guard let source = AVAudioFormat(streamDescription: &description),
              let decoded = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: AVAudioChannelCount(format.channels)),
              let decoder = AVAudioConverter(from: source, to: decoded),
              let resampler = AVAudioConverter(from: decoded, to: output) else { return nil }
        self.format = format
        self.source = source
        self.decoded = decoded
        self.output = output
        self.decoder = decoder
        self.resampler = resampler
        resampler.downmix = true
    }

    func decode(_ frames: [Data]) -> AVAudioPCMBuffer? {
        guard let packets = packed(frames),
              let sound = convert(packets, with: decoder, into: decoded, capacity: frames.count * AACFormat.samplesPerFrame) else { return nil }
        let capacity = Int((Double(sound.frameLength) * output.sampleRate / decoded.sampleRate).rounded(.up)) + 64
        return convert(sound, with: resampler, into: output, capacity: capacity)
    }

    /// The frames laid end to end in the buffer the system's decoder reads.
    private func packed(_ frames: [Data]) -> AVAudioCompressedBuffer? {
        guard let longest = frames.map(\.count).max(), longest > 0 else { return nil }
        let buffer = AVAudioCompressedBuffer(format: source, packetCapacity: AVAudioPacketCount(frames.count), maximumPacketSize: longest)
        guard let packets = buffer.packetDescriptions else { return nil }
        var offset = 0
        for (index, frame) in frames.enumerated() {
            frame.copyBytes(to: buffer.data.advanced(by: offset).assumingMemoryBound(to: UInt8.self), count: frame.count)
            packets[index] = AudioStreamPacketDescription(mStartOffset: Int64(offset), mVariableFramesInPacket: 0, mDataByteSize: UInt32(frame.count))
            offset += frame.count
        }
        buffer.packetCount = AVAudioPacketCount(frames.count)
        buffer.byteLength = UInt32(offset)
        return buffer
    }

    /// One pass of a converter over one buffer. The converter keeps what it needs for the next pass, so the sound joins up.
    private func convert(_ input: AVAudioBuffer, with converter: AVAudioConverter, into format: AVAudioFormat, capacity: Int) -> AVAudioPCMBuffer? {
        guard let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)) else { return nil }
        nonisolated(unsafe) var pending: AVAudioBuffer? = input
        var failure: NSError?
        let status = converter.convert(to: result, error: &failure) { _, state in
            guard let buffer = pending else {
                state.pointee = .noDataNow
                return nil
            }
            pending = nil
            state.pointee = .haveData
            return buffer
        }
        guard status != .error, result.frameLength > 0 else { return nil }
        return result
    }
}
