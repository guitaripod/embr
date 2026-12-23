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
        /// Twitch's own master playlist, whose sound-only variant is read.
        let master: URL
        /// The address of that variant where it is known, so the master need not be read again.
        var track: URL?
        /// Whether this is a live stream, listened to at its end. Anything else is read a little ahead of the picture.
        let isLive: Bool
        /// The recording Twitch is writing of the page's live stream, when that is what is read.
        var recording: RunningRecording?
    }

    enum Phase: Equatable {
        case idle
        case starting
        case listening
        /// No words come. It may still be trying, and goes on by itself once the sound is there again.
        case failed
    }

    enum Failure: Error {
        /// The stream has no track of sound alone, which another try would not change.
        case noSoundTrack
        case masterUnread
    }

    let phase = CurrentValueSubject<Phase, Never>(.idle)
    let lines = PassthroughSubject<SpokenLine, Never>()
    /// Each piece of speech as soon as it is written down, before it is translated.
    let clauses = PassthroughSubject<SpokenClause, Never>()
    /// Whether the streamer speaks another language than the one listened for, so what is written down makes no sense.
    let isLost = CurrentValueSubject<Bool, Never>(false)
    /// The viewer said that this is the language, so what is written down is read whatever sense it makes.
    var isTrusted = false
    private var certainty = SpeechCertainty()
    private(set) var ledger = SpokenLedger()
    private(set) var stretches = ListenedStretches()
    private(set) var languages: Languages? {
        didSet { ledger.language = languages?.read?.minimalIdentifier }
    }
    private(set) var source: Source?
    /// The moment the listening has come to, or begins at.
    private(set) var position: Double?
    /// Whether it has come to the newest there is.
    private(set) var isAtEnd = false

    /// Where the page's picture is on the stream's clock; nil until it knows.
    var pictureTime: () -> Double? = { nil }
    /// The tape of the live stream's sound, which also knows the track of the session the page plays.
    var tape: () -> SoundTape? = { nil }
    /// Told how long each line took to translate.
    var onTranslated: ((TimeInterval) -> Void)?
    /// Makes what puts the words into the language that is read.
    var makeTranslator: (_ spoken: Locale, _ read: Locale.Language) -> (any LineTranslating)? = { spoken, read in
        guard #available(iOS 26.0, *) else { return nil }
        return LineTranslator(from: spoken.language, to: read, joiner: SpokenLanguage.joiner(for: spoken.identifier))
    }
    /// How long before the picture the listening begins, for a viewer who asks what was just said.
    var lookBack = 0.0 {
        didSet {
            guard lookBack > oldValue, isListening, let picture = pictureTime(),
                  stretches.knownUntil(from: picture - lookBack, passingHoles: true) < picture else { return }
            begin()
        }
    }

    private var task: Task<Void, Never>?
    private var translator: (any LineTranslating)?
    private var retelling: Task<Void, Never>?
    /// Whether a recording was listened to right to its end, so nothing runs until the picture goes somewhere else.
    private var cameToEnd = false
    private(set) var run = 0
    /// What the engine has been given and has not written down yet. It is lost when the listening goes elsewhere.
    private var unwritten = ListenedStretches()
    /// Lines that were said at another time than the engine first told.
    private var moves: [(line: SpokenLine, from: Double, to: Double)] = []
    private let session: URLSession

    /// The picture of a live stream starts about ten seconds behind the newest sound.
    private static let liveStart = 12.0
    /// How far ahead of the picture a recording is read.
    private static let recordingLead = 45.0
    /// Sound said long ago comes faster than the engine works through it, so no more is fetched while this much waits.
    private static let backlogGoal = 15.0
    /// How many tenths of a second to wait for the player to read its session's master.
    private static let trackLooks = 40
    private static let retryLimit = 6
    /// How many times in a row the sound may break off before nobody is to wait for its words.
    private static let briefBreaks = 1
    /// A line this close to the picture stays where it is.
    private static let stillness = 1.0
    /// A run that lasted this long was a good one, so the next failure starts counting again.
    private static let goodRun: TimeInterval = 90
    /// How many of the lines before the picture are put into a language the viewer goes over to: about ten minutes. They
    /// go in groups, the ones right before the picture first.
    private static let retold = 200
    private static let retoldAtOnce = 12

    init(session: URLSession = StreamListener.makeSession()) {
        self.session = session
    }

    /// A session that leaves nothing of the sound on the disk.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.networkServiceType = .avStreaming
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }

    deinit {
        session.invalidateAndCancel()
    }

    var isListening: Bool { task != nil || cameToEnd }

    /// Starts listening, or goes over to another stream or other languages. The models have to be on the device. What was
    /// heard stays, unless it was heard as another language than is spoken.
    func listen(to source: Source, in languages: Languages) {
        let isSame = isListening && phase.value != .failed && source == self.source && languages.spoken == self.languages?.spoken
        if languages.spoken != self.languages?.spoken {
            forget()
            self.languages = languages
        }
        self.source = source
        read(in: languages.read)
        if !isSame { begin() }
    }

    /// Puts the words into another language from now on, or leaves them as they are spoken for nil, and the lines around
    /// the picture as well: they are what a viewer goes over to it for.
    func read(in language: Locale.Language?) {
        guard let spoken = languages?.spoken, language != languages?.read else { return }
        languages = Languages(spoken: spoken, read: language)
        renewTranslator()
        MidgarLog.info("listening: read \(language.map { "in " + $0.minimalIdentifier } ?? "as spoken")", category: .listening)
        stopRetelling()
        guard let language, let translator = makeTranslator(spoken, language) else { return }
        retelling = Task { [weak self] in await self?.retell(in: language.minimalIdentifier, with: translator) }
    }

    private func renewTranslator() {
        translator = languages.flatMap { languages in languages.read.flatMap { makeTranslator(languages.spoken, $0) } }
    }

    private func stopRetelling() {
        retelling?.cancel()
        retelling = nil
    }

    private func retell(in language: String, with translator: any LineTranslating) async {
        for group in linesToRetell() {
            await translator.breakOff()
            for line in group where line.translation?.language != language {
                let words = await translator.translate(line.spoken)
                guard !Task.isCancelled else { return }
                if let words { ledger.retell(line.id, as: SpokenLine.Translation(words, in: language)) }
            }
        }
    }

    /// The lines from the one on the picture on, which was heard ahead of it, and then those before it, going back.
    private func linesToRetell() -> [ArraySlice<SpokenLine>] {
        let lines = ledger.lines
        let here = max(0, ledger.lines(until: pictureTime() ?? .infinity).count - 2)
        let first = max(0, here - Self.retold)
        return [lines[here...]] + stride(from: here, to: first, by: -Self.retoldAtOnce).map { lines[max(first, $0 - Self.retoldAtOnce) ..< $0] }
    }

    func stop() {
        stopRetelling()
        guard isListening else { return }
        run += 1
        task?.cancel()
        task = nil
        cameToEnd = false
        takeBackUnwritten()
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
        stopRetelling()
        ledger.removeAll()
        stretches.removeAll()
        unwritten.removeAll()
        moves.removeAll()
        certainty = SpeechCertainty()
        isLost.send(false)
    }

    /// Leaves what was heard but never written down to be listened to again.
    private func takeBackUnwritten() {
        for part in unwritten.stretches { stretches.remove(from: part.lowerBound, to: part.upperBound) }
        unwritten.removeAll()
    }

    /// Goes over to `source`, from the first moment after the picture nobody listened to yet.
    func goOn(with source: Source) {
        guard isListening else { return }
        self.source = source
        begin()
    }

    private func begin() {
        guard #available(iOS 26.0, *), let source, let languages else { return phase.send(.failed) }
        task?.cancel()
        run += 1
        let run = run
        cameToEnd = false
        renewTranslator()
        takeBackUnwritten()
        phase.send(.starting)
        position = nil
        isAtEnd = false
        MidgarLog.info("listening: \(languages.spoken.identifier) to \(languages.read?.minimalIdentifier ?? "as spoken"), \(name(of: source))", category: .listening)
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                let began = Date()
                do {
                    try await self?.listen(to: source, in: languages, run: run)
                    break
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.takeBackUnwritten()
                    failures = Date().timeIntervalSince(began) > Self.goodRun ? 1 : failures + 1
                    MidgarLog.notice("listening: broke off (\(failures)): \(error)", category: .listening)
                    guard failures < Self.retryLimit, error as? Failure != .noSoundTrack else {
                        self?.finish(run, as: .failed)
                        return
                    }
                    if failures > Self.briefBreaks { self?.phase.send(.failed) }
                    try? await Task.sleep(for: .seconds(failures * failures))
                }
            }
            self?.finish(run, as: .idle)
        }
    }

    private func name(of source: Source) -> String {
        guard let picture = pictureTime(), !source.isLive || source.recording == nil else { return source.isLive ? "live" : "recording" }
        let start = stretches.knownUntil(from: picture - lookBack)
        let kind = source.recording != nil ? "running recording" : source.isLive ? "live" : "recording"
        return String(format: "%@ from %.0f s after the picture", kind, start - picture)
    }

    private func finish(_ run: Int, as phase: Phase) {
        guard run == self.run else { return }
        task = nil
        cameToEnd = phase == .idle
        self.phase.send(phase)
    }

    @available(iOS 26.0, *)
    private func listen(to source: Source, in languages: Languages, run: Int) async throws {
        let playlist = try await soundPlaylist(of: source)
        let reader = try await SpeechReader(locale: languages.spoken)
        do {
            try Task.checkCancellation()
            try await hear(playlist, of: source, in: languages, with: reader, run: run)
        } catch {
            await reader.stop()
            throw error
        }
        await reader.stop()
    }

    /// Gives `reader` the sound and writes down what it makes of it, until a recording is over or this is cancelled.
    @available(iOS 26.0, *)
    private func hear(_ playlist: URL, of source: Source, in languages: Languages, with reader: SpeechReader, run: Int) async throws {
        let start = start(in: source)
        if case .at(let moment) = start, run == self.run { position = moment }
        let ear = StreamEar(playlist: playlist, origin: origin(of: source), start: start, turn: { [weak self] piece in
            await reader.backlog < Self.backlogGoal ? await self?.turn(of: piece, in: source) ?? .pass : .wait
        }, session: session)
        try await withThrowingTaskGroup(of: Bool.self) { group in
            group.addTask {
                for try await heard in ear.sound() {
                    switch heard {
                    case .sound(let sound): try await reader.hear(sound)
                    case .standstill: await reader.settle()
                    case .nothing, .end: break
                    }
                    await self.note(heard, in: source, run: run)
                }
                try Task.checkCancellation()
                await reader.finish()
                return true
            }
            group.addTask {
                for try await written in reader.written {
                    switch written {
                    case .clause(let clause): await self.write(clause, run: run)
                    case .move(let move): await self.note(move)
                    case .certainty(let certainty, let letters, let from): await self.note(certainty, of: letters, from: from, run: run)
                    }
                }
                return false
            }
            let soundIsOver = try await group.next() == true
            if soundIsOver { _ = try await group.next() }
            group.cancelAll()
        }
    }

    private func start(in source: Source) -> StreamEar.Start {
        guard let picture = pictureTime() else { return .behindEnd(source.isLive ? Self.liveStart + lookBack : .infinity) }
        return .at(stretches.knownUntil(from: picture - lookBack))
    }

    private func origin(of source: Source) -> StreamEar.Origin {
        if let recording = source.recording { return .running(recording) }
        return source.isLive ? .live(tape()) : .past
    }

    /// Whether a piece is to be listened to now: not when it was already, and in a recording not long before the picture
    /// gets there.
    private func turn(of piece: DatedPlaylist.Segment, in source: Source) -> StreamEar.Turn {
        if stretches.knownUntil(from: piece.start) >= piece.end - ListenedStretches.seam { return .pass }
        guard !source.isLive, let picture = pictureTime() else { return .hear }
        return piece.start > picture + Self.recordingLead ? .wait : .hear
    }

    private func note(_ heard: StreamEar.Heard, in source: Source, run: Int) {
        guard run == self.run else { return }
        switch heard {
        case .sound(let sound):
            if phase.value != .listening { phase.send(.listening) }
            stretches.add(from: sound.at, to: sound.at + sound.seconds)
            unwritten.add(from: sound.at, to: sound.at + sound.seconds)
            position = sound.at + sound.seconds
            isAtEnd = false
        case .nothing(let from, let to):
            if source.isLive { stretches.addHole(from: from, to: to) } else { stretches.add(from: from, to: to) }
            position = to
            isAtEnd = false
        case .end, .standstill:
            isAtEnd = true
        }
    }

    func write(_ clause: SpokenClause, run: Int) async {
        guard run == self.run else { return }
        guard SpokenLanguage.isReadable(clause.text), !ledger.covers((clause.from + clause.to) / 2), isUnderstood else {
            return unwritten.remove(from: -.infinity, to: clause.to)
        }
        clauses.send(clause)
        let began = Date()
        let told = await tell(clause.text, run: run)
        guard run == self.run, !Task.isCancelled else { return }
        unwritten.remove(from: -.infinity, to: clause.to)
        guard let told, isUnderstood else { return }
        if told.translation != nil { onTranslated?(Date().timeIntervalSince(began)) }
        lines.send(ledger.add(from: clause.from, to: clause.to, spoken: clause.text, translation: told.translation, ready: pictureTime()))
        moveLines()
    }

    private struct Told {
        /// Nil for words that are read as they are spoken, and for those that could not be translated: they are better than
        /// nothing.
        let translation: SpokenLine.Translation?
    }

    /// Puts the words into the language that is read once that is done, which the viewer may change meanwhile. Nil when
    /// the listening went elsewhere: the words are nothing to a translator that follows other ones.
    private func tell(_ words: String, run: Int) async -> Told? {
        while run == self.run {
            guard let language = languages?.read?.minimalIdentifier, let translator else { return Told(translation: nil) }
            let text = await translator.translate(words)
            if translator === self.translator { return Told(translation: text.map { SpokenLine.Translation($0, in: language) }) }
        }
        return nil
    }

    /// Whether what is written down can be read.
    var isUnderstood: Bool { isTrusted || !isLost.value }

    /// Takes back the lines that make no sense and writes none until they do again.
    private func note(_ certainty: Double, of letters: Int, from moment: Double, run: Int) {
        guard run == self.run, self.certainty.note(letters: letters, certainty: certainty, from: moment) else { return }
        MidgarLog.info("listening: \(self.certainty.isLost ? "this is not \(languages?.spoken.identifier ?? "")" : "understands again")", category: .listening)
        if let doubted = self.certainty.doubtedFrom, !isTrusted { ledger.removeLines(from: doubted) }
        isLost.send(self.certainty.isLost)
    }

    /// Notes when a line was really said. It is moved there at once, or after it was read when it is on the picture.
    private func note(_ move: Settlement.Move) {
        guard let line = ledger.lines.last(where: { $0.from == move.clause.from && $0.to == move.clause.to }) else { return }
        moves.append((line, move.from, move.to))
        moveLines()
    }

    private func moveLines() {
        guard !moves.isEmpty else { return }
        let picture = pictureTime() ?? -.infinity
        moves.removeAll { line, from, to in
            guard picture < min(line.from, from) - Self.stillness || picture > max(line.shownUntil(in: ledger.language), to) + Self.stillness else { return false }
            ledger.move(line, from: from, to: to)
            return true
        }
    }

    /// The sound-only track. A live page's is the one of the session its player has opened, or is about to: another
    /// session would have its ads at other times than the picture.
    private func soundPlaylist(of source: Source) async throws -> URL {
        if let track = source.track { return track }
        if source.isLive, let tape = tape() {
            for _ in 0 ..< Self.trackLooks {
                if let track = tape.url { return track }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        guard let text = await HLSPlaylistClient(session: session).playlist(at: source.master) else { throw Failure.masterUnread }
        guard let track = HLSPlaylistParser.qualities(text).first(where: \.isAudioOnly)?.url else { throw Failure.noSoundTrack }
        return track
    }
}
