import Combine
import EmbrCore
import Foundation
import MidgarCore

/// Listens to one page's stream ahead of its picture and writes down what is said, in the language it is said in and in
/// the viewer's own. Everything happens on the device and stays in memory: the sound is read from Twitch's sound-only
/// track, Apple's speech and translation models do the rest, and the lines go when the page does.
@MainActor
final class StreamListener {
    struct Languages: Equatable {
        /// The language the streamer speaks.
        let spoken: Locale
        /// The language the viewer reads, or nil to read the words as they are spoken.
        let read: Locale.Language?
    }

    /// Where the sound is read from.
    struct Source: Equatable {
        /// Twitch's own master playlist for the page's session, whose sound-only variant is read.
        let master: URL
        /// Whether the playlist is still being written at its end, as a live stream's is. A recording is read a little
        /// ahead of the picture instead of at its end.
        let isLive: Bool
    }

    enum Phase: Equatable {
        case idle
        case starting
        case listening
        case failed
    }

    enum Failure: Error {
        case noSoundTrack
        case unsupported
    }

    let phase = CurrentValueSubject<Phase, Never>(.idle)
    let lines = PassthroughSubject<SpokenLine, Never>()
    /// Each piece of speech as soon as it is written down, before it is translated.
    let clauses = PassthroughSubject<SpokenClause, Never>()
    private(set) var ledger = SpokenLedger()
    private(set) var stretches = ListenedStretches()
    private(set) var languages: Languages?
    private(set) var source: Source?

    /// Where the page's picture is on the stream's clock; nil until it knows.
    var pictureTime: () -> Double? = { nil }
    /// Told how long each line took to translate.
    var onTranslated: ((TimeInterval) -> Void)?

    private var task: Task<Void, Never>?
    private var run = 0
    private let session: URLSession

    /// The picture of a live stream starts about ten seconds behind the newest sound.
    private static let liveStart = 12.0
    /// How far ahead of the picture a recording is read.
    private static let recordingLead = 45.0
    private static let retryLimit = 6
    /// A run that lasted this long was a good one, so the next failure starts counting again.
    private static let goodRun: TimeInterval = 90

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.networkServiceType = .avStreaming
        configuration.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: configuration)
    }

    deinit {
        session.invalidateAndCancel()
    }

    var isListening: Bool { task != nil }

    /// Starts listening, or goes over to another stream or other languages. The models have to be on the device.
    func listen(to source: Source, in languages: Languages) {
        guard source != self.source || languages != self.languages || task == nil else { return }
        if languages != self.languages { forget() }
        self.source = source
        self.languages = languages
        begin()
    }

    func stop() {
        guard task != nil else { return }
        run += 1
        task?.cancel()
        task = nil
        phase.send(.idle)
        MidgarLog.info("listening: stopped after \(ledger.lines.count) lines", category: .listening)
    }

    #if DEBUG
    /// Fills the ledger with a script for a capture, and hands on each line when it would have been heard.
    func pose(_ script: [SpokenLine], in languages: Languages) {
        self.languages = languages
        ledger.removeAll()
        for line in script {
            ledger.add(from: line.from, to: line.to, spoken: line.spoken, translation: line.translation, ready: line.ready)
        }
        task = Task { [weak self] in
            for line in script {
                while let self, let picture = self.pictureTime(), picture < line.ready ?? line.from { try? await Task.sleep(for: .seconds(0.1)) }
                guard !Task.isCancelled else { return }
                self?.clauses.send(SpokenClause(text: line.spoken, from: line.from, to: line.to))
            }
        }
    }
    #endif

    /// Every line written so far is there before it is said, now that the picture goes elsewhere.
    func forgetArrivals() {
        ledger.forgetArrivals()
    }

    /// Drops everything that was written down.
    func forget() {
        ledger.removeAll()
        stretches.removeAll()
    }

    /// Starts again from the picture, after it jumped to a part that was not listened to.
    func followPicture() {
        guard task != nil, let picture = pictureTime(), let source, !source.isLive,
              stretches.knownUntil(from: picture) <= picture else { return }
        begin()
    }

    private func begin() {
        guard #available(iOS 26.0, *), let source, let languages else { return phase.send(.failed) }
        task?.cancel()
        run += 1
        let run = run
        phase.send(.starting)
        MidgarLog.info("listening: \(languages.spoken.identifier) to \(languages.read?.minimalIdentifier ?? "as spoken"), \(source.isLive ? "live" : "recording")", category: .listening)
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                let began = Date()
                do {
                    try await self?.listen(to: source, in: languages, run: run)
                    break
                } catch {
                    guard !Task.isCancelled else { return }
                    failures = Date().timeIntervalSince(began) > Self.goodRun ? 1 : failures + 1
                    MidgarLog.notice("listening: broke off (\(failures)): \(error)", category: .listening)
                    guard failures < Self.retryLimit, !(error is Failure) else {
                        self?.finish(run, as: .failed)
                        return
                    }
                    try? await Task.sleep(for: .seconds(failures * failures))
                }
            }
            self?.finish(run, as: .idle)
        }
    }

    private func finish(_ run: Int, as phase: Phase) {
        guard run == self.run else { return }
        task = nil
        self.phase.send(phase)
    }

    @available(iOS 26.0, *)
    private func listen(to source: Source, in languages: Languages, run: Int) async throws {
        guard let playlist = await Self.soundPlaylist(of: source.master) else { throw Failure.noSoundTrack }
        let reader = try await SpeechReader(locale: languages.spoken)
        let ear = StreamEar(playlist: playlist, start: start(in: source), horizon: horizon(of: source), session: session)
        let translator = translator(for: languages)
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for try await sound in ear.sound() {
                        try await reader.hear(sound)
                        await self.noteHeard(sound, run: run)
                    }
                }
                group.addTask {
                    for try await clause in reader.clauses { await self.write(clause, with: translator, run: run) }
                }
                try await group.next()
                group.cancelAll()
            }
        } catch {
            await reader.stop()
            throw error
        }
        await reader.stop()
    }

    @available(iOS 26.0, *)
    private func translator(for languages: Languages) -> LineTranslator? {
        languages.read.map {
            LineTranslator(from: languages.spoken.language, to: $0, joiner: SpokenLanguage.joiner(for: languages.spoken.identifier))
        }
    }

    private func start(in source: Source) -> StreamEar.Start {
        guard let picture = pictureTime() else { return .behindEnd(source.isLive ? Self.liveStart : .infinity) }
        return .at(stretches.knownUntil(from: picture))
    }

    private func horizon(of source: Source) -> (@Sendable () async -> Double)? {
        guard !source.isLive else { return nil }
        return { @MainActor [weak self] in (self?.pictureTime() ?? 0) + Self.recordingLead }
    }

    private func noteHeard(_ sound: StreamEar.Sound, run: Int) {
        guard run == self.run else { return }
        if phase.value == .starting { phase.send(.listening) }
        stretches.add(from: sound.at, to: sound.at + sound.seconds)
    }

    @available(iOS 26.0, *)
    private func write(_ clause: SpokenClause, with translator: LineTranslator?, run: Int) async {
        guard run == self.run, SpokenLanguage.isReadable(clause.text), !ledger.covers((clause.from + clause.to) / 2) else { return }
        clauses.send(clause)
        let began = Date()
        let translation = await translator?.translate(clause.text)
        guard run == self.run, translator == nil || translation != nil else { return }
        if translator != nil { onTranslated?(Date().timeIntervalSince(began)) }
        lines.send(ledger.add(from: clause.from, to: clause.to, spoken: clause.text, translation: translation, ready: pictureTime()))
    }

    private static func soundPlaylist(of master: URL) async -> URL? {
        guard let text = await HLSPlaylistClient().playlist(at: master) else { return nil }
        return HLSPlaylistParser.qualities(text).first { $0.isAudioOnly }?.url
    }
}
