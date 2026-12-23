import AVFoundation
import EmbrCore
import MidgarCore
import Speech

/// Writes down a stream's sound with Apple's speech model, on the device, and hands on each clause as soon as it is
/// long enough to read and has stopped changing (`SteadyCutter`).
@available(iOS 26.0, *)
actor SpeechReader {
    enum Failure: Error {
        case soundUnreadable
        case fellBehind
    }

    enum Written: Sendable {
        /// The next clause, with the stream's own time of its first and last word.
        case clause(SpokenClause)
        /// When a clause handed on before was really said.
        case move(Settlement.Move)
        /// How sure the engine was of the words it settled last, from 0 to 1, how many letters they are and when they were
        /// said.
        case certainty(Double, letters: Int, from: Double)
    }

    /// What is written down, in the order it was said. Ends when the reader is finished and throws when the engine gives
    /// up.
    nonisolated let written: AsyncThrowingStream<Written, Error>

    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let output: AsyncThrowingStream<Written, Error>.Continuation
    private var decoder: SoundDecoder?
    private var clock = SoundClock()
    private var cutter: SteadyCutter
    private var results: Task<Void, Never>?
    /// Seconds of sound the engine has worked through.
    private var analyzed = 0.0

    /// More sound than this waiting for the engine means the device cannot keep up from where it is.
    private static let backlogLimit = 45.0

    /// The one shape of transcriber the app uses, so a model's readiness is asked for the same module it is used with.
    static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.transcriptionConfidence, .audioTimeRange]
        )
    }

    init(locale: Locale) async throws {
        transcriber = Self.transcriber(for: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Failure.soundUnreadable
        }
        self.format = format
        cutter = SteadyCutter(joiner: SpokenLanguage.joiner(for: locale.identifier))
        (written, output) = AsyncThrowingStream.makeStream()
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

    /// Writes down what was heard so far to its last word, though more may come. The engine waits for the end of a
    /// sentence, and would join its first half to what is said after an ad.
    func settle() async {
        try? await analyzer.finalize(through: nil)
    }

    /// Writes down what was heard to its last word. No more sound can be given after.
    func finish() async {
        input.finish()
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            MidgarLog.info("listening: the last words were lost: \(error.localizedDescription)", category: .listening)
            output.finish()
        }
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
        let end = result.range.end.seconds
        analyzed = max(analyzed, end)
        guard result.isFinal else {
            for clause in cutter.grow(String(result.text.characters), to: end) { hand(on: clause) }
            return
        }
        note(certaintyOf: result.text, from: result.range.start.seconds)
        let settlement = cutter.settle(timed(result.text, from: result.range.start.seconds, to: end), to: end)
        for move in settlement.moves { output.yield(.move(move.moved { clock.time(at: $0) })) }
        for clause in settlement.rest { hand(on: clause) }
    }

    private func hand(on clause: SpokenClause) {
        output.yield(.clause(clause.moved { clock.time(at: $0) }))
    }

    /// The settled words with the time of each, which the engine tells to a sixteenth of a second.
    private func timed(_ text: AttributedString, from: Double, to: Double) -> [TimedText] {
        text.runs.map { run in
            let words = String(text[run.range].characters)
            guard let range = run.audioTimeRange else { return TimedText(words, from: from, to: to) }
            return TimedText(words, from: range.start.seconds, to: range.end.seconds)
        }
    }

    private func note(certaintyOf text: AttributedString, from start: Double) {
        var sum = 0.0, letters = 0
        for run in text.runs {
            guard let confidence = run.transcriptionConfidence else { continue }
            let count = text[run.range].characters.count
            sum += confidence * Double(count)
            letters += count
        }
        guard letters > 0 else { return }
        output.yield(.certainty(sum / Double(letters), letters: letters, from: clock.time(at: start)))
    }
}
