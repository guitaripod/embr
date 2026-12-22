import EmbrCore
import Foundation
import MidgarCore

/// Reads from the pieces the player plays on what clock their encoder stamps them, for captions to be tied to it. The
/// stamp stands at the front of a piece, so little of it is loaded, and it is read again now and then, because a
/// streamer who reconnects starts a new clock. The one known until then is given meanwhile, since the player waits for no
/// list, and stays for as long as it is right.
actor StampReader {
    private static let life = 30.0
    /// A piece that told no stamp is followed by others like it, so the next look is this many seconds of the stream later.
    private static let pause = 8.0
    /// The stamp stands well before this many bytes, or the piece is of a kind nobody has seen yet.
    private static let mostBytes = 262_144
    private static let timeout: TimeInterval = 5

    private let session: URLSession
    private(set) var tie: CaptionTrack.Tie?
    private var isReading = false
    /// The moment of the piece the tie was last found right by.
    private var checkedAt = -Double.infinity
    /// The moment of the last piece that was looked at.
    private var triedAt = -Double.infinity
    private var initializations: [URL: Data] = [:]

    init(session: URLSession) {
        self.session = session
    }

    /// Reads the tie between the two clocks at the newest piece of the playlist `text` the player has from `url`, unless
    /// the one there is still fresh.
    func read(in text: String, from url: URL) async {
        guard !isReading, let segment = DatedPlaylist(text, url: url)?.segments.last else { return }
        guard abs(segment.start - checkedAt) >= Self.life, abs(segment.start - triedAt) >= Self.pause else { return }
        isReading = true
        triedAt = segment.start
        defer { isReading = false }
        guard let stamp = await stamp(of: segment) else { return }
        checkedAt = segment.start
        let found = CaptionTrack.Tie(moment: segment.start, stamp: stamp)
        guard tie?.agrees(with: found) != true else { return }
        MidgarLog.info(String(format: "captions tied to stamp %.2f%@", stamp, tie == nil ? "" : ", the encoder began anew"), category: .playback)
        tie = found
    }

    private func stamp(of segment: DatedPlaylist.Segment) async -> Double? {
        var initialization: Data?
        if let address = segment.initialization {
            initialization = await self.initialization(at: address)
            guard initialization != nil else { return nil }
        }
        var front = Data()
        do {
            for try await bytes in ByteStream.bytes(of: segment.url, in: session, timeout: Self.timeout) {
                front.append(bytes)
                if let stamp = MediaStamp.start(of: front, initialization: initialization) { return stamp }
                if front.count > Self.mostBytes { break }
            }
        } catch {
            MidgarLog.info("captions could not be tied: \(error.localizedDescription)", category: .playback)
        }
        return nil
    }

    private func initialization(at address: URL) async -> Data? {
        if let known = initializations[address] { return known }
        let request = URLRequest(url: address, timeoutInterval: Self.timeout)
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        initializations = [address: data]
        return data
    }
}
