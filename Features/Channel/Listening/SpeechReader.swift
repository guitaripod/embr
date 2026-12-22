import AVFoundation
import EmbrCore
import MidgarCore
import Speech

/// Writes down a stream's sound with Apple's speech model, on the device, and hands on each clause as soon as it is
/// long enough to read and has stopped changing (`SteadyCutter`).
@available(iOS 26.0, *)
actor SpeechReader {
    /// A clause with the stream's own time of its first and last word.
    struct Clause: Sendable {
        let text: String
        let from: Double
        let to: Double
    }

    enum Failure: Error {
        case soundUnreadable
        case fellBehind
    }

    /// The clauses in the order they were said. Ends when the reader is finished and throws when the engine gives up.
    nonisolated let clauses: AsyncThrowingStream<Clause, Error>

    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let output: AsyncThrowingStream<Clause, Error>.Continuation
    private var decoder: SoundDecoder?
    private var clock = SoundClock()
    private var cutter: SteadyCutter
    private var results: Task<Void, Never>?
    /// Seconds of sound the engine has worked through.
    private var analyzed = 0.0
    /// How sure the engine was of what it settled lately, 0 to 1, weighted towards the newest.
    private(set) var certainty = 1.0

    /// More sound than this waiting for the engine means the device cannot keep up from where it is.
    private static let backlogLimit = 45.0

    /// The one shape of transcriber the app uses, so a model's readiness is asked for the same module it is used with.
    static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.transcriptionConfidence]
        )
    }

    init(locale: Locale) async throws {
        transcriber = Self.transcriber(for: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Failure.soundUnreadable
        }
        self.format = format
        cutter = SteadyCutter(joiner: SpokenLanguage.joiner(for: locale.identifier))
        (clauses, output) = AsyncThrowingStream.makeStream()
        let (sound, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
        await analyzer.setVolatileRangeChangedHandler { [weak self] range, _, _ in
            let end = range.end.seconds
            Task { await self?.noteAnalyzed(to: end) }
        }
        try await analyzer.start(inputSequence: sound)
        results = Task { [weak self, transcriber] in
            do {
                for try await result in transcriber.results { await self?.read(result) }
                self?.output.finish()
            } catch {
                self?.output.finish(throwing: error)
            }
        }
    }

    /// Gives the engine the next stretch of sound.
    func hear(_ sound: StreamEar.Sound) throws {
        if decoder?.format != sound.format { decoder = SoundDecoder(from: sound.format, to: format) }
        guard let decoder else { throw Failure.soundUnreadable }
        guard let buffer = decoder.decode(sound.frames) else { return }
        clock.add(Double(buffer.frameLength) / format.sampleRate, saidAt: sound.at)
        input.yield(AnalyzerInput(buffer: buffer))
        if clock.heard - analyzed > Self.backlogLimit { throw Failure.fellBehind }
    }

    /// Stops at once; what was not written down yet is dropped.
    func stop() async {
        input.finish()
        results?.cancel()
        await analyzer.cancelAndFinishNow()
        output.finish()
    }

    /// Seconds of sound still waiting for the engine.
    var backlog: Double { max(0, clock.heard - analyzed) }

    private func noteAnalyzed(to end: Double) {
        analyzed = max(analyzed, end)
    }

    private func read(_ result: SpeechTranscriber.Result) {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespaces)
        let end = result.range.end.seconds
        analyzed = max(analyzed, end)
        if result.isFinal {
            noteCertainty(of: result.text)
            if let clause = cutter.settle(text, from: result.range.start.seconds, to: end) { hand(on: clause) }
        } else {
            for clause in cutter.grow(text, to: end) { hand(on: clause) }
        }
    }

    private func hand(on clause: SpokenClause) {
        output.yield(Clause(text: clause.text, from: clock.time(at: clause.from), to: clock.time(at: clause.to)))
    }

    private func noteCertainty(of text: AttributedString) {
        var sum = 0.0, letters = 0.0
        for run in text.runs {
            guard let confidence = run.transcriptionConfidence else { continue }
            let count = Double(text[run.range].characters.count)
            sum += confidence * count
            letters += count
        }
        guard letters > 0 else { return }
        let weight = min(1, letters / 200)
        certainty += (sum / letters - certainty) * weight
    }
}
