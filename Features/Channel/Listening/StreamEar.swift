import EmbrCore
import Foundation
import MidgarCore

/// Reads a stream's sound ahead of the picture. On a live stream it stays at the very end of what Twitch has: it opens
/// the segment Twitch is still writing and hands its sound on every tenth of a second, between a tenth of a second and a
/// second and a half after it was said (December 2026), while a viewer hears it about ten seconds after. It can begin
/// up to four and a half minutes before that and catches up as fast as the listener takes it. In a recording it runs
/// ahead of the picture and waits there.
nonisolated struct StreamEar: Sendable {
    /// A stretch of AAC frames said one after another, starting at `at` on the stream's clock.
    struct Sound: Sendable {
        let frames: [Data]
        let format: AACFormat
        let at: Double

        var seconds: Double { Double(frames.count) * format.frameSeconds }

        /// What of it was said from `moment` on, nil when it was over by then.
        func from(_ moment: Double) -> Sound? {
            guard at < moment else { return self }
            let before = Int((moment - at) / format.frameSeconds)
            guard before < frames.count else { return nil }
            return Sound(frames: Array(frames.dropFirst(before)), format: format, at: at + Double(before) * format.frameSeconds)
        }
    }

    enum Heard: Sendable {
        case sound(Sound)
        /// Nothing more is to be had of this part: the stream had nothing there, Twitch did not give it, or it was heard
        /// before.
        case nothing(from: Double, to: Double)
        /// That was the newest there is; more comes as Twitch writes it.
        case end
        /// The stream has stood still for a few seconds, through an ad or because the streamer's connection is gone, so
        /// what was said last is said.
        case standstill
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

    /// What to do with a piece whose turn it is.
    enum Turn: Sendable {
        case hear
        /// Not yet: the picture is far behind it, or the listener has enough to work through.
        case wait
        /// It was heard before.
        case pass
    }

    /// What the playlist belongs to, which says on what clock its pieces are.
    enum Origin: Sendable {
        /// A live stream, with the tape of what Twitch no longer lists.
        case live(SoundTape?)
        /// The recording Twitch is writing of a live stream, on the stream's clock.
        case running(RunningRecording)
        /// A past broadcast, by the position in the video.
        case past
    }

    let playlist: URL
    let origin: Origin
    let start: Start
    /// Asked before every piece. The newest ones of a live stream do not wait.
    let turn: @Sendable (DatedPlaylist.Segment) async -> Turn
    let session: URLSession

    /// How many playlist reads in a row may fail before the ear gives up and the page has to hand it a new address.
    private static let failureLimit = 5
    /// How many reads in a row may bring nothing new before a live stream is taken to stand still: about three seconds.
    private static let quietLimit = 10
    private static let segmentTimeout: TimeInterval = 8
    /// How long before the moment to begin at the listening does, so its first word is heard whole.
    private static let runUp = 1.0

    func sound() -> AsyncThrowingStream<Heard, Error> {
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

    private func listen(_ out: AsyncThrowingStream<Heard, Error>.Continuation) async throws {
        var rewriter = LivePlaylistRewriter(latency: .hyper)
        var unpacker = Unpacker(session: session)
        var list = try await read(&rewriter)
        var position = beginning(in: list)
        if case .live(let tape?) = origin {
            while let from = position, let piece = tape.piece(from: from), piece.start < (list.segments.first?.start ?? .infinity) - ListenedStretches.seam {
                note(holeFrom: position, to: piece.start, out)
                let isWhole = try await take(piece, with: &unpacker, waits: true, out)
                try Task.checkCancellation()
                if !isWhole { tape.lose(piece) }
                position = piece.end
                if tape.piece(from: piece.end).map({ $0.start >= (list.segments.first?.start ?? 0) - ListenedStretches.seam }) ?? true {
                    list = try await read(&rewriter)
                }
            }
        }
        var next = position.flatMap { list.segment(at: $0 + ListenedStretches.seam) } ?? list.segments.first
        var heard = -1, quiet = 0
        while !Task.isCancelled {
            guard let segment = next else {
                out.yield(.end)
                guard list.isGrowing else { return }
                try await Task.sleep(for: reloadPause(after: quiet))
                quiet += 1
                if isLive, quiet == Self.quietLimit { out.yield(.standstill) }
                list = try await read(&rewriter)
                next = list.segment(after: heard)
                continue
            }
            quiet = 0
            note(holeFrom: position, to: segment.start, out)
            _ = try await take(segment, with: &unpacker, waits: !isLive, out)
            position = segment.end
            heard = segment.sequence
            next = list.segment(after: heard)
        }
    }

    private var isLive: Bool {
        if case .live = origin { true } else { false }
    }

    /// A live playlist grows by two seconds at a time and is read again at once, a recording's by ten. One that stands
    /// still, through an ad or while the streamer's connection is gone, is read once a second.
    private func reloadPause(after quiet: Int) -> Duration {
        guard isLive else { return .seconds(4) }
        return quiet < Self.quietLimit ? .milliseconds(300) : .seconds(1)
    }

    /// Nothing before this is handed on: a piece of a recording can hold ten seconds nobody asked for.
    private var earliest: Double {
        if case .at(let time) = start { time - Self.runUp } else { -.infinity }
    }

    private func beginning(in list: DatedPlaylist) -> Double? {
        switch start {
        case .at(let time): time
        case .behindEnd(let seconds): seconds.isFinite ? list.segments.last.map { $0.end - seconds } : nil
        }
    }

    private func note(holeFrom position: Double?, to start: Double, _ out: AsyncThrowingStream<Heard, Error>.Continuation) {
        guard let position, start > position + ListenedStretches.seam else { return }
        out.yield(.nothing(from: position, to: start))
    }

    /// Listens to one piece when its turn comes. Returns false when Twitch did not give all of it.
    private func take(
        _ segment: DatedPlaylist.Segment, with unpacker: inout Unpacker, waits: Bool, _ out: AsyncThrowingStream<Heard, Error>.Continuation
    ) async throws -> Bool {
        while true {
            switch await turn(segment) {
            case .hear: break
            case .wait where waits:
                try await Task.sleep(for: .milliseconds(500))
                continue
            case .wait: break
            case .pass:
                out.yield(.nothing(from: segment.start, to: segment.end))
                return true
            }
            break
        }
        let end = await unpacker.unpack(segment) { sound in
            if let sound = sound.from(earliest) { out.yield(.sound(sound)) }
        }
        guard !Task.isCancelled, end < segment.end - ListenedStretches.seam else { return true }
        out.yield(.nothing(from: end, to: segment.end))
        return false
    }

    /// Reads the playlist, trying again for a few seconds through a network that comes and goes.
    private func read(_ rewriter: inout LivePlaylistRewriter) async throws -> DatedPlaylist {
        for attempt in 0 ..< Self.failureLimit {
            try Task.checkCancellation()
            if attempt > 0 { try await Task.sleep(for: .seconds(Double(attempt))) }
            let request = URLRequest(url: playlist, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.segmentTimeout)
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let list = parsed(String(decoding: data, as: UTF8.self), &rewriter) else { continue }
            return list
        }
        throw Failure.playlistUnreadable
    }

    private func parsed(_ text: String, _ rewriter: inout LivePlaylistRewriter) -> DatedPlaylist? {
        switch origin {
        case .live(let tape):
            tape?.note(text, from: playlist)
            return DatedPlaylist(rewriter.rewrite(text, playlistURL: playlist), url: playlist)
        case .running(let recording): return DatedPlaylist(recording.playlist(text, url: playlist), url: playlist)
        case .past: return DatedPlaylist(text, url: playlist, dated: false)
        }
    }

    /// Takes the frames out of one segment after another, keeping the initialization segment that fragmented MP4 needs.
    private struct Unpacker {
        let session: URLSession
        private var initialization: URL?
        private var sound: SoundUnpacker?

        init(session: URLSession) {
            self.session = session
        }

        /// Hands on the sound of `segment` as it arrives and returns the moment it reached. A segment that breaks off is
        /// left at what came of it: the next one starts at its own time.
        mutating func unpack(_ segment: DatedPlaylist.Segment, handOn: (Sound) -> Void) async -> Double {
            await prepare(for: segment)
            guard var sound else { return segment.start }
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
            return at
        }

        private mutating func prepare(for segment: DatedPlaylist.Segment) async {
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
