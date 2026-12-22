import EmbrCore
import Foundation
import MidgarCore

/// Reads a stream's sound ahead of the picture. On a live stream it stays at the very end of what Twitch has: it opens
/// the segment Twitch is still writing and hands its sound on every tenth of a second, between a tenth of a second and a
/// second and a half after it was said (December 2026), while a viewer hears it about ten seconds after. In a recording
/// it runs ahead of the playhead and waits there.
nonisolated struct StreamEar: Sendable {
    /// A stretch of AAC frames said one after another, starting at `at` on the stream's clock.
    struct Sound: Sendable {
        let frames: [Data]
        let format: AACFormat
        let at: Double

        var seconds: Double { Double(frames.count) * format.frameSeconds }
    }

    enum Failure: Error {
        case playlistUnreadable
    }

    /// Where in the stream to begin.
    enum Start: Sendable {
        /// With what is said at this moment of the stream's clock.
        case at(Double)
        /// This many seconds before the newest sound, for a page that does not know yet where its picture will begin.
        case behindEnd(Double)
    }

    let playlist: URL
    let start: Start
    /// How far on the stream's clock the ear may listen for now, asked again before every segment. A live stream has no
    /// such limit.
    let horizon: (@Sendable () async -> Double)?
    let session: URLSession

    /// How many playlist reads in a row may fail before the ear gives up and the page has to hand it a new address.
    private static let failureLimit = 5
    private static let reloadPause = Duration.milliseconds(300)
    private static let segmentTimeout: TimeInterval = 8

    func sound() -> AsyncThrowingStream<Sound, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await listen(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func listen(_ out: AsyncThrowingStream<Sound, Error>.Continuation) async throws {
        var rewriter = LivePlaylistRewriter(latency: .hyper)
        var known = try await read(&rewriter)
        var next = first(in: known)
        var heard = (next?.sequence ?? 0) - 1
        var unpacker = Unpacker(session: session)
        while !Task.isCancelled {
            guard let segment = next else {
                guard known.isGrowing else { return }
                try await Task.sleep(for: Self.reloadPause)
                known = try await read(&rewriter)
                next = known.segment(after: heard)
                continue
            }
            try await waitForHorizon(before: segment)
            await unpacker.unpack(segment) { out.yield($0) }
            heard = segment.sequence
            next = known.segment(after: heard)
        }
    }

    private func first(in known: SoundPlaylist) -> SoundPlaylist.Segment? {
        switch start {
        case .at(let time): return known.segment(at: time)
        case .behindEnd(let seconds): return known.segments.last.flatMap { known.segment(at: $0.end - seconds) }
        }
    }

    private func waitForHorizon(before segment: SoundPlaylist.Segment) async throws {
        guard let horizon else { return }
        while await horizon() < segment.start { try await Task.sleep(for: .seconds(1)) }
    }

    /// Reads the playlist, trying again for a few seconds through a network that comes and goes.
    private func read(_ rewriter: inout LivePlaylistRewriter) async throws -> SoundPlaylist {
        for attempt in 0 ..< Self.failureLimit {
            try Task.checkCancellation()
            if attempt > 0 { try await Task.sleep(for: .seconds(Double(attempt))) }
            let request = URLRequest(url: playlist, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.segmentTimeout)
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let sounds = SoundPlaylist(rewriter.rewrite(String(decoding: data, as: UTF8.self), playlistURL: playlist), url: playlist) else { continue }
            return sounds
        }
        throw Failure.playlistUnreadable
    }

    /// Takes the frames out of one segment after another, keeping the initialization segment that fragmented MP4 needs.
    private struct Unpacker {
        let session: URLSession
        private var initialization: URL?
        private var sound: SoundUnpacker?

        init(session: URLSession) {
            self.session = session
        }

        /// Hands on the sound of `segment` as it arrives. A segment that breaks off is left at what came of it: the
        /// next one starts at its own time.
        mutating func unpack(_ segment: SoundPlaylist.Segment, handOn: (Sound) -> Void) async {
            await prepare(for: segment)
            guard var sound else { return }
            sound.startSegment()
            var at = segment.start
            do {
                for try await bytes in ByteStream.bytes(of: segment.url, in: session, timeout: StreamEar.segmentTimeout) {
                    let frames = sound.feed(bytes)
                    guard !frames.isEmpty, let format = sound.format else { continue }
                    let piece = Sound(frames: frames, format: format, at: at)
                    at += piece.seconds
                    handOn(piece)
                }
            } catch {
                if !Task.isCancelled { MidgarLog.info("ear lost part of a segment: \(error.localizedDescription)", category: .listening) }
            }
            self.sound = sound
        }

        private mutating func prepare(for segment: SoundPlaylist.Segment) async {
            guard sound == nil || segment.initialization != initialization else { return }
            initialization = segment.initialization
            guard let address = segment.initialization else {
                sound = SoundUnpacker(initializationSegment: nil)
                return
            }
            let data = try? await session.data(for: URLRequest(url: address, timeoutInterval: StreamEar.segmentTimeout)).0
            sound = data.map { SoundUnpacker(initializationSegment: $0) }
        }
    }
}
