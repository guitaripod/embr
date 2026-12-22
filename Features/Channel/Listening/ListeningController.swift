import Combine
import EmbrCore
import Foundation
import MidgarCore
import UIKit

/// Decides whether a page listens to its stream, in which language and for whom, and keeps the listener going through
/// token refreshes, pauses and language changes. A page listens only while something needs it: subtitles, a message
/// waiting to be read aloud, or the list of what was said.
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
        /// The language's model is on its way, from 0 to 1.
        case downloading(Locale, Double)
        case starting
        case listening
        case failed
    }

    let listener = StreamListener()
    let status = CurrentValueSubject<Status, Never>(.off)
    private(set) var tally = ListeningTally()

    private(set) weak var page: VideoViewController?
    private let languages: ListeningLanguages
    private var reasons = Set<Reason>()
    private var source: StreamListener.Source?
    private var twitchLanguage: String?
    private var chosenLanguage: String?
    private var readsTranslation = true
    private var settling: Task<Void, Never>?
    private var tallyTimer: Timer?
    private var beganAt: Double?
    private var cancellables = Set<AnyCancellable>()

    /// The first lines after a start were said before the picture reached them, so they say nothing about being in time.
    private static let warmUp = 6.0

    init(page: VideoViewController, languages: ListeningLanguages = .shared) {
        self.page = page
        self.languages = languages
        listener.pictureTime = { [weak page] in page?.pictureTime }
        listener.onTranslated = { [weak self] seconds in self?.tally.add(translation: seconds) }
        listener.phase.dropFirst().sink { [weak self] phase in self?.phaseChanged(to: phase) }.store(in: &cancellables)
        listener.lines.sink { [weak self] line in self?.lineArrived(line) }.store(in: &cancellables)
    }

    /// The page loaded a session of its stream: the first one, or a new one after its token ran out.
    func streamLoaded(_ resolution: PlaybackResolution, isLive: Bool) {
        source = (resolution.upstreamMasterURL ?? directMaster(of: resolution)).map { StreamListener.Source(master: $0, isLive: isLive) }
        settle()
    }

    func setTwitchLanguage(_ label: String?) {
        guard label != twitchLanguage else { return }
        twitchLanguage = label
        settle()
    }

    /// The language the viewer says the streamer speaks, or nil to go by Twitch's label.
    func setChosenLanguage(_ identifier: String?) {
        guard identifier != chosenLanguage else { return }
        chosenLanguage = identifier
        settle()
    }

    func setReadsTranslation(_ translated: Bool) {
        guard translated != readsTranslation else { return }
        readsTranslation = translated
        settle()
    }

    func need(_ reason: Reason, _ needed: Bool) {
        let changed = needed ? reasons.insert(reason).inserted : reasons.remove(reason) != nil
        if changed { settle() }
    }

    func stop() {
        settling?.cancel()
        settling = nil
        reasons = []
        listener.stop()
        endTally()
        status.send(.off)
    }

    /// The language the stream is spoken in, as far as the page knows.
    var spokenLanguage: String? { chosenLanguage ?? SpokenLanguage.identifier(forTwitch: twitchLanguage) }

    private func directMaster(of resolution: PlaybackResolution) -> URL? {
        let url = resolution.standardPlaylistURL
        return url.host?.hasSuffix("ttvnw.net") == true ? url : nil
    }

    private func settle() {
        settling?.cancel()
        settling = Task { [weak self] in await self?.settleNow() }
    }

    private func settleNow() async {
        guard #available(iOS 26.0, *), ListeningLanguages.isSupported, !reasons.isEmpty, let source else {
            listener.stop()
            status.send(.off)
            return
        }
        guard let name = spokenLanguage else { return status.send(.languageUnknown) }
        guard let spoken = await languages.speechLocale(for: name) else {
            listener.stop()
            return status.send(.unsupported(name))
        }
        guard !Task.isCancelled, await bringModel(for: spoken) else { return }
        let read = await translationTarget(from: spoken)
        guard !Task.isCancelled else { return }
        listener.listen(to: source, in: StreamListener.Languages(spoken: spoken, read: read))
    }

    /// Whether the speech model is on the device, downloading it first when a viewer asked to see something.
    @available(iOS 26.0, *)
    private func bringModel(for spoken: Locale) async -> Bool {
        switch await languages.speechReadiness(of: spoken) {
        case .ready:
            return true
        case .unsupported:
            status.send(.unsupported(spoken.identifier))
            return false
        case .needsDownload:
            guard reasons != [.answers] else { return false }
            status.send(.downloading(spoken, 0))
            do {
                try await languages.prepare(spoken) { [weak self] fraction in self?.status.send(.downloading(spoken, fraction)) }
                return !Task.isCancelled
            } catch {
                MidgarLog.notice("listening: \(spoken.identifier) could not be downloaded: \(error.localizedDescription)", category: .listening)
                if !Task.isCancelled { status.send(.failed) }
                return false
            }
        }
    }

    /// The language to translate into, or nil when the viewer reads the words as spoken, already speaks the
    /// streamer's language, or the pair is not on the device.
    private func translationTarget(from spoken: Locale) async -> Locale.Language? {
        let own = ChatTranslator.shared.target
        guard readsTranslation, own.languageCode != spoken.language.languageCode else { return nil }
        return await languages.translationReadiness(from: spoken, to: own) == .ready ? own : nil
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
            status.send(.listening)
        case .failed:
            endTally()
            status.send(.failed)
        }
    }

    private func lineArrived(_ line: SpokenLine) {
        guard let picture = line.ready, let lead = line.lead else { return }
        beganAt = beganAt ?? picture
        guard let beganAt, line.from > beganAt + Self.warmUp else { return }
        tally.add(lead: lead)
    }

    /// Once a minute the log says how well the listening goes, with nothing of what was said.
    private func beginTally() {
        guard tallyTimer == nil else { return }
        tally.removeAll()
        tallyTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportTally() }
        }
    }

    private func endTally() {
        tallyTimer?.invalidate()
        tallyTimer = nil
        if tally.count > 0 { reportTally() }
    }

    private func reportTally() {
        MidgarLog.info("listening: \(tally.summary), thermal \(ProcessInfo.processInfo.thermalState.rawValue)", category: .listening)
        tally.removeAll()
    }
}

extension VideoViewController {
    /// Where the picture is on the stream's own clock: the program date of the frame on screen for a live stream, the
    /// position in the video for a recording. Nil until the player knows.
    var pictureTime: Double? {
        guard let item = (player as? HLSVideoPlayer)?.avPlayer.currentItem else { return nil }
        if source.isLive { return item.currentDate()?.timeIntervalSince1970 }
        let position = item.currentTime().seconds
        return position.isFinite ? position : nil
    }
}
