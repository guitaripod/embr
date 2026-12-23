import Combine
import EmbrCore
import Foundation
import MidgarCore
import UIKit

/// Decides whether a page listens to its stream, in which language and for whom, and keeps the listener going through
/// token refreshes, pauses and language changes. A page listens only while something needs it: subtitles, a message
/// waiting to be read aloud, or the list of what was said. It never downloads a model or uses paid data unasked; the
/// status says what it waits for.
@MainActor
final class ListeningController {
    enum Reason: Hashable {
        case subtitles
        case answers
        case list
        case check
    }

    enum Status: Equatable {
        case off
        /// Twitch does not say which language this is.
        case languageUnknown
        /// The language cannot be written down on this device; its identifier.
        case unsupported(String)
        /// Apple's translation does not go from the one to the other.
        case untranslatable(Locale, Locale.Language)
        /// The viewer is on data that costs them and has not said yes to using it for this.
        case needsMobileData
        case needsTranslation(Locale, Locale.Language)
        case needsModel(Locale)
        /// The language's model is on its way, from 0 to 1.
        case downloading(Locale, Double)
        case starting
        case listening
        /// What is said is not in this language, so it cannot be written down.
        case unsure(Locale)
        case failed

        /// Whether words come, or will once there is somebody to read them. Nothing stands in their way that has to be put
        /// right first.
        var bringsWords: Bool {
            switch self {
            case .off, .starting, .listening: true
            default: false
            }
        }

        /// Whether the viewer can help by saying which language this is.
        var asksForLanguage: Bool {
            switch self {
            case .languageUnknown, .unsure: true
            default: false
            }
        }
    }

    let listener = StreamListener()
    let status = CurrentValueSubject<Status, Never>(.off)
    /// Sends when the page learns in which language its stream is spoken, or the viewer corrects it.
    let languageChanges = PassthroughSubject<Void, Never>()
    /// How many seconds behind live the picture has to play for the words to be there in time on this device, once that
    /// is known.
    let needed = CurrentValueSubject<Double?, Never>(nil)
    private(set) var tally = ListeningTally()
    private var writing = WritingTime()

    private(set) weak var page: VideoViewController?
    /// Whether what is written down can be read at the moment. A page nobody can read stops listening after a while.
    var isRead: () -> Bool = { true }
    /// How many seconds before the picture gets to them words have to be there to be read, where the player draws them.
    var readAhead = 0.0
    /// The player draws the words while its picture floats, so they are needed sooner there, and the picture makes for
    /// where they are in time right away instead of once lines have come late.
    var isFloating = false {
        didSet {
            guard isFloating != oldValue else { return }
            writing.readAhead = isFloating ? CaptionTrack.lead : 0
            sayWhatIsNeeded()
        }
    }

    private let languages: ListeningLanguages
    private let store: SettingsStore
    private let network: NetworkMonitor
    private var reasons = Set<Reason>()
    /// The stream the page plays, and whether the recording Twitch is writing of it is listened to meanwhile.
    private var stream: StreamListener.Source?
    private var place = ListeningPlan.Place.stream
    private var following: Task<Void, Never>?
    private var twitchLanguage: String?
    private var chosenLanguage: String?
    private var target: Locale.Language?
    /// The languages the viewer asked for on this page, whose models may be downloaded.
    private var allowed = Set<String>()
    private var settling: Task<Void, Never>?
    /// Counts the looks at what is on the device, so an old one's download says nothing over a newer one.
    private var look = 0
    private var tallyTimer: Timer?
    private var heartbeat: Timer?
    private var idleSince: Date?
    private var isResting = false
    private var beganAt: Double?
    private var cancellables = Set<AnyCancellable>()
    #if DEBUG
    var isPosed = false
    private var posedStatus: Status?

    /// Shows `status` instead of listening, for a capture.
    func pose(_ status: Status) {
        posedStatus = status
        settle()
    }
    #endif

    /// The first lines after a start were said before the picture reached them, so they say nothing about being in time.
    private static let warmUp = 6.0
    /// How long a paused or unread page goes on listening, so a short break loses nothing.
    private static let patience: TimeInterval = 45
    /// A list opened without subtitles begins with the last words, which are what its viewer asks for, and then goes back
    /// for what was said before them.
    private static let lastWords = 40.0
    private static let lookBack = 120.0
    /// How many times a model's download may fail before the viewer is told; it is tried again all the while.
    private static let quietFailures = 1
    /// How long the picture has to stay where the viewer put it, who may skip several times in a row.
    private static let settleTime: TimeInterval = 0.4

    init(page: VideoViewController, languages: ListeningLanguages = .shared, store: SettingsStore = .shared, network: NetworkMonitor = .shared) {
        self.page = page
        self.languages = languages
        self.store = store
        self.network = network
        listener.pictureTime = { [weak self, weak page] in page?.pictureTime.map { $0 + (self?.readAhead ?? 0) } }
        listener.tape = { [weak page] in page?.rewinding?.sounds }
        listener.onTranslated = { [weak self] seconds in self?.tally.add(translation: seconds) }
        listener.phase.dropFirst().sink { [weak self] phase in self?.phaseChanged(to: phase) }.store(in: &cancellables)
        listener.lines.sink { [weak self] line in self?.lineArrived(line) }.store(in: &cancellables)
        listener.isLost.dropFirst().removeDuplicates().sink { [weak self] _ in self?.sayWhatIsHeard() }.store(in: &cancellables)
        network.costs.dropFirst().map { _ in () }
            .merge(with: store.changes.map(\.subtitlePreferences.usesMobileData).removeDuplicates().dropFirst().map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.settle() }
            .store(in: &cancellables)
    }

    /// The page loaded a session of its stream: the first one, or a new one after its token ran out.
    func streamLoaded(_ resolution: PlaybackResolution, isLive: Bool) {
        stream = (resolution.upstreamMasterURL ?? directMaster(of: resolution)).map { StreamListener.Source(master: $0, isLive: isLive) }
        settle()
    }

    func setTwitchLanguage(_ label: String?) {
        guard label != twitchLanguage else { return }
        twitchLanguage = label
        guard chosenLanguage == nil else { return }
        languageChanges.send()
        settle()
    }

    /// The language the viewer says the streamer speaks, or nil to go by Twitch's label.
    func setChosenLanguage(_ identifier: String?) {
        guard identifier != chosenLanguage else { return }
        chosenLanguage = identifier
        languageChanges.send()
        settle()
    }

    /// Whether the viewer is sure of the language, so words that seem to make no sense in it are shown all the same.
    func trustLanguage(_ isTrusted: Bool) {
        listener.isTrusted = isTrusted
        sayWhatIsHeard()
    }

    private func sayWhatIsHeard() {
        guard listener.phase.value == .listening, let spoken = listener.languages?.spoken else { return }
        status.send(listener.isUnderstood ? .listening : .unsure(spoken))
    }

    /// The language to put the words into, or nil to leave them as they are spoken.
    func setTarget(_ language: Locale.Language?) {
        guard language != target else { return }
        target = language
        settle()
    }

    func need(_ reason: Reason, _ needed: Bool) {
        guard needed ? reasons.insert(reason).inserted : reasons.remove(reason) != nil else { return }
        listener.lookBack = needs(.list) && !needs(.subtitles) ? max(listener.lookBack, Self.lastWords) : 0
        followPage()
        settle()
    }

    func needs(_ reason: Reason) -> Bool { reasons.contains(reason) }

    /// Whether anything on the page wants the stream listened to at the moment.
    var isNeeded: Bool { !reasons.isEmpty }

    /// The viewer asked for something on this page that may need the spoken language's model, which is then downloaded
    /// without asking again. Asked for once more after it failed, it is tried again at once.
    func allowModel() {
        guard let spokenLanguage, allowed.insert(spokenLanguage).inserted || status.value == .failed else { return }
        settle()
    }

    /// Looks again at what is on the device, after the system's own sheet brought a translation or the viewer asks to
    /// try once more.
    func settle() {
        settling?.cancel()
        look += 1
        settling = Task { [weak self] in await self?.settleNow() }
    }

    func stop() {
        settling?.cancel()
        settling = nil
        following?.cancel()
        following = nil
        reasons = []
        heartbeat?.invalidate()
        heartbeat = nil
        listener.stop()
        endTally()
        status.send(.off)
    }

    /// The viewer goes to another part of the stream: what was heard there is there before it is said, and what was not
    /// is listened to once they stop going further.
    func pictureMoves() {
        listener.forgetArrivals()
        following?.cancel()
        following = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.settleTime))
            guard !Task.isCancelled else { return }
            self?.followPicture()
        }
    }

    /// Listens where the viewer is about to be when nobody has listened there yet, and at the stream's end again once
    /// they are back there.
    private func followPicture() {
        guard listener.isListening, let page, let stream, let picture = page.pictureTime else { return }
        if listener.lookBack == Self.lastWords, let position = listener.position, position > picture { listener.lookBack = Self.lookBack }
        let rewinding = page.rewinding
        let known = listener.stretches.knownUntil(from: picture - listener.lookBack, passingHoles: rewinding?.playsRecording != true)
        let next = ListeningPlan.change(
            from: stream.isLive ? place : .recording, at: listener.position, isAtEnd: listener.isAtEnd,
            picture: stream.isLive && !page.isBehind ? nil : picture, known: known,
            tapeHolds: rewinding?.sounds?.holds(known) ?? false,
            recording: stream.isLive ? rewinding?.recordingStart : 0
        )
        guard let next else { return }
        if stream.isLive { place = next }
        if let source { listener.goOn(with: source) }
    }

    /// What is listened to: the page's stream, or its recording while the viewer is far back in it.
    private var source: StreamListener.Source? {
        guard place == .recording, let open = page?.rewinding?.openRecording else { return stream }
        return StreamListener.Source(master: open.master, track: open.qualities.first { $0.isAudioOnly }?.url, isLive: false, recording: open.recording)
    }

    /// Whether Twitch has said which language this is, or the viewer has.
    var knowsLanguage: Bool { chosenLanguage != nil || twitchLanguage != nil }
    var twitchsLanguage: String? { SpokenLanguage.identifier(forTwitch: twitchLanguage) }
    var viewersLanguage: String? { chosenLanguage }

    /// The language the stream is spoken in, as far as the page knows.
    var spokenLanguage: String? { chosenLanguage ?? twitchsLanguage }

    private func directMaster(of resolution: PlaybackResolution) -> URL? {
        let url = resolution.standardPlaylistURL
        return url.host?.hasSuffix("ttvnw.net") == true ? url : nil
    }

    /// Whether the stream's sound may be read beside its picture where the device is: not on data that costs the viewer
    /// unless they said yes.
    static func mayUseData(_ network: NetworkMonitor = .shared, _ store: SettingsStore = .shared) -> Bool {
        !network.costs.value || store.current.subtitlePreferences.usesMobileData
    }

    private func wait(_ status: Status) {
        listener.stop()
        self.status.send(status)
    }

    private func settleNow() async {
        #if DEBUG
        if isPosed { return status.send(reasons.isEmpty ? .off : posedStatus ?? .listening) }
        #endif
        guard #available(iOS 26.0, *), ListeningLanguages.isSupported, !reasons.isEmpty, !isResting, page?.tellsTime == true, let source else {
            return wait(.off)
        }
        guard let name = spokenLanguage else { return wait(.languageUnknown) }
        let locale = await languages.speechLocale(for: name)
        guard !Task.isCancelled else { return }
        guard let spoken = locale else { return wait(.unsupported(name)) }
        var read: Locale.Language?
        if !needs(.subtitles), !needs(.list) {
            read = listener.languages?.spoken == spoken ? listener.languages?.read : nil
        } else if let target, target.languageCode != spoken.language.languageCode {
            let readiness = await languages.translationReadiness(from: spoken, to: target)
            guard !Task.isCancelled else { return }
            switch readiness {
            case .ready: read = target
            case .needsDownload: return wait(.needsTranslation(spoken, target))
            case .unsupported: return wait(.untranslatable(spoken, target))
            }
        }
        guard Self.mayUseData(network, store) else { return wait(.needsMobileData) }
        guard await bringModel(for: spoken, named: name), !Task.isCancelled else { return }
        await languages.use(spoken)
        guard !Task.isCancelled else { return }
        listener.listen(to: source, in: StreamListener.Languages(spoken: spoken, read: read))
    }

    /// Whether the speech model is on the device, downloading it first when the viewer asked for this language.
    @available(iOS 26.0, *)
    private func bringModel(for spoken: Locale, named name: String) async -> Bool {
        let readiness = await languages.speechReadiness(of: spoken), look = look
        guard !Task.isCancelled else { return false }
        switch readiness {
        case .ready:
            return true
        case .unsupported:
            wait(.unsupported(name))
            return false
        case .needsDownload:
            guard allowed.contains(name) else {
                wait(.needsModel(spoken))
                return false
            }
            wait(.downloading(spoken, 0))
            return await ModelDownload().run {
                try await languages.prepare(spoken) { [weak self] share in
                    guard let self, self.look == look, share > 0 || self.status.value != .failed else { return }
                    self.status.send(.downloading(spoken, share))
                }
            } failed: { count, error in
                MidgarLog.notice("listening: \(spoken.identifier) could not be downloaded (\(count)): \(error.localizedDescription)", category: .listening)
                if count > Self.quietFailures { status.send(.failed) }
            }
        }
    }

    private func followPage() {
        guard !reasons.isEmpty else {
            heartbeat?.invalidate()
            heartbeat = nil
            isResting = false
            idleSince = nil
            return
        }
        guard heartbeat == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beat() }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    /// Once a second: a page that is paused, in the background or not read rests after a while and wakes at once, and a
    /// part nobody listened to yet is found before the picture gets there.
    private func beat() {
        guard let page else { return stop() }
        if isIdle(page) {
            let since = idleSince ?? Date()
            idleSince = since
            if !isResting, Date().timeIntervalSince(since) > Self.patience {
                isResting = true
                MidgarLog.info("listening: rests", category: .listening)
                settle()
            }
        } else {
            idleSince = nil
            if isResting {
                isResting = false
                settle()
            }
        }
        followPicture()
    }

    private func isIdle(_ page: VideoViewController) -> Bool {
        #if DEBUG
        if needs(.check) { return false }
        #endif
        if !page.currentState.isOn { return true }
        if UIApplication.shared.applicationState == .background, !page.isPiPActive { return true }
        return reasons == [.subtitles] && !isRead()
    }

    private func phaseChanged(to phase: StreamListener.Phase) {
        switch phase {
        case .idle:
            endTally()
        case .starting:
            beganAt = nil
            beginTally()
            status.send(.starting)
        case .listening:
            beganAt = beganAt ?? page?.pictureTime
            beginTally()
            status.send(.listening)
            sayWhatIsHeard()
        case .failed:
            endTally()
            status.send(.failed)
        }
    }

    private func lineArrived(_ line: SpokenLine) {
        guard page?.isBehind != true, let picture = line.ready, let lead = line.lead else { return }
        beganAt = beganAt ?? picture
        guard let beganAt, line.from > beganAt + Self.warmUp else { return }
        tally.add(lead: lead)
        guard stream?.isLive == true else { return }
        let latency = Date().timeIntervalSince1970 - picture + readAhead
        writing.add(latency - lead - readAhead, playingAt: latency)
        sayWhatIsNeeded()
    }

    private func sayWhatIsNeeded() {
        if writing.needed != needed.value { needed.send(writing.needed) }
    }

    /// Once a minute the log says how well the listening goes, with nothing of what was said.
    private func beginTally() {
        guard tallyTimer == nil else { return }
        tally.removeAll()
        tallyTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.minutePassed() }
        }
    }

    /// The language counts as used for as long as it is listened to, so what other pages listen to does not push it out.
    private func minutePassed() {
        reportTally()
        if let spoken = listener.languages?.spoken { languages.noteUse(of: spoken) }
    }

    private func endTally() {
        tallyTimer?.invalidate()
        tallyTimer = nil
        if tally.count > 0 { reportTally() }
    }

    private func reportTally() {
        let behind = needed.value.map { String(format: ", needs %.1f s behind live", $0) } ?? ""
        MidgarLog.info("listening: \(tally.summary)\(behind), thermal \(ProcessInfo.processInfo.thermalState.rawValue)", category: .listening)
        tally.removeAll()
    }
}

extension VideoViewController {
    /// Whether the player can say where its picture is, which Twitch's own web player cannot.
    var tellsTime: Bool { !(player is WebViewPlayer) }

    /// Where the picture is on the stream's own clock: the program date of the frame on screen for a live stream, the
    /// position in the video for a recording. Nil until the player knows.
    var pictureTime: Double? {
        #if DEBUG
        if player is DemoVideoPlayer, !source.isLive { return lastProgress.current }
        #endif
        if source.isLive { return rewinding?.moment }
        guard let item = (player as? HLSVideoPlayer)?.avPlayer.currentItem else { return nil }
        let position = item.currentTime().seconds
        return position.isFinite ? position : nil
    }
}
