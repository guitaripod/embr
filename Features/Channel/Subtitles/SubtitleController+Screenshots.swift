#if DEBUG
import EmbrCore
import UIKit

extension SubtitleController {
    /// `SHOT_SUBTITLES=spoken|<language>|off` turns subtitles on for this launch without a stream to hear, with the
    /// invented streamer's lines from `DemoSpeech`; `SHOT_SUBTITLETEXT="3=First line|2.5=Second line"` (seconds each
    /// takes, then the words) replaces them, `SHOT_SUBTITLELINE=<number>` has them say only that line of theirs and
    /// holds it for three minutes, `SHOT_SUBTITLESIZE=<0.7 to 2>` sets the text size, and `SHOT_SUBTITLESTATE=model|
    /// downloading|translation|data|unknown|unsure|starting|failed` shows what the page says while something is missing.
    /// `SHOT_ANSWERS=1` has the demo viewer and another chatter ask something the streamer then reads aloud.
    /// `SHOT_SAIDLIST=<seconds>` opens what was said, which then reaches back a minute and a half
    /// (`SHOT_SAIDSINCE=<seconds>`). `SHOT_SUBTITLELOOK=<preset>` dresses the subtitles, `SHOT_SUBTITLETOP=1` puts them at the
    /// head of the picture, and `SHOT_LOOKSHEET=<seconds>` opens the sheet with it on. `SHOT_SUBTITLECHOOSE=<seconds>` turns subtitles on as a viewer does in the menu, and
    /// `SHOT_SUBTITLEWAIT=<seconds>,<seconds>` turns Wait for Subtitles on and off again. The choice is saved as the viewer's,
    /// so this works in the demo only, which starts from nothing, or with `SHOT_SUBTITLESPOSED=1` over a real stream in a
    /// simulator. `SHOT_PIPAT=<seconds>` starts picture in picture there, and `SHOT_SUBTITLENEED=<seconds>` has the subtitles
    /// need the picture that much farther behind live than the stream plays, as on a slower device.
    func poseForScreenshotIfAsked() {
        if let at = ScreenshotRouter.option("PipAt").flatMap(Double.init) {
            ScreenshotRouter.after(at) { [weak self] in (self?.page?.player as? HLSVideoPlayer)?.startPictureInPicture() }
        }
        guard page?.player is DemoVideoPlayer || ScreenshotRouter.option("SubtitlesPosed") != nil, let pose = ScreenshotRouter.option("Subtitles") else { return }
        listening.isPosed = true
        let choice: SubtitleChoice = pose == "off" ? .off : pose == "spoken" ? .asSpoken : .translated(pose)
        let asks = ScreenshotRouter.option("Answers") != nil
        let opensList = ScreenshotRouter.option("SaidList").flatMap(Double.init)
        let since = ScreenshotRouter.option("SaidSince").flatMap(Double.init) ?? 90
        let picture = page?.source.isLive == false ? Double(DemoWorld.pastPosition) : page?.pictureTime ?? Date().timeIntervalSince1970
        let start = picture + (asks ? (ScreenshotRouter.option("SubtitleLine") == nil ? 7 : 11) : opensList == nil ? 1 : -since)
        if let opensList { ScreenshotRouter.after(opensList) { [weak self] in self?.showList() } }
        if let look = ScreenshotRouter.option("SubtitleLook").flatMap(SubtitleLook.template(id:)) { looks.poseForScreenshots(look) }
        if let opensLook = ScreenshotRouter.option("LookSheet").flatMap(Double.init) { ScreenshotRouter.after(opensLook) { [weak self] in self?.showLook() } }
        let spoken = Locale(identifier: Self.posedLanguage(of: channel))
        listening.listener.pose(script(from: start, readIn: choice), in: .init(spoken: spoken, read: nil))
        store.update { settings in
            var preferences = settings.subtitlePreferences
            preferences.own = choice.stored
            preferences.foreign = choice.stored
            preferences.atTop = ScreenshotRouter.option("SubtitleTop") == nil ? nil : true
            preferences.scale = ScreenshotRouter.option("SubtitleSize").flatMap(Double.init)
            settings.subtitles = preferences
        }
        if let at = ScreenshotRouter.option("SubtitleChoose").flatMap(Double.init) { ScreenshotRouter.after(at) { [weak self] in self?.choose(.asSpoken) } }
        for (index, at) in (ScreenshotRouter.option("SubtitleWait") ?? "").split(separator: ",").compactMap({ Double($0) }).enumerated() {
            ScreenshotRouter.after(at) { [weak self] in self?.poseWait(index.isMultiple(of: 2)) }
        }
        if let state = ScreenshotRouter.option("SubtitleState").flatMap(Self.state(named:)) { listening.pose(state) }
        if let more = ScreenshotRouter.option("SubtitleNeed").flatMap(Double.init) { poseNeed(more) }
    }

    private func poseWait(_ waits: Bool) {
        page?.requestedLatency == .hyper || waitsForWords ? setWaitsForWords(waits) : setDeclinesDelay(!waits)
    }

    /// Waits until the player knows how far behind live the stream plays by itself.
    private func poseNeed(_ more: Double) {
        guard let natural = (page?.player as? HLSVideoPlayer)?.pace.natural else {
            return ScreenshotRouter.after(1) { [weak self] in self?.poseNeed(more) }
        }
        listening.needed.send(natural + more)
    }

    private static func posedLanguage(of channel: String?) -> String {
        switch channel {
        case "kitsunetea": "ja-JP"
        case "paperlantern": "es-ES"
        default: "en-US"
        }
    }

    private func script(from start: Double, readIn choice: SubtitleChoice) -> [SpokenLine] {
        guard let text = ScreenshotRouter.option("SubtitleText") else {
            let language: String? = switch choice {
            case .translated(let identifier): Locale.Language(identifier: identifier).minimalIdentifier
            case .off: Self.viewerLanguages.first
            case .asSpoken: nil
            }
            if let number = ScreenshotRouter.option("SubtitleLine").flatMap(Int.init) {
                return DemoSpeech.held(number, of: channel ?? "", from: start, readIn: language)
            }
            return DemoSpeech.ledger(of: channel ?? "", from: start, readIn: language)
        }
        var at = start, lines: [SpokenLine] = []
        for part in text.split(separator: "|") {
            let pieces = part.split(separator: "=", maxSplits: 1)
            guard pieces.count == 2, let seconds = Double(pieces[0]) else { continue }
            lines.append(SpokenLine(id: lines.count, from: at, to: at + seconds, spoken: String(pieces[1]), translation: nil, ready: at - 4))
            at += seconds + 0.4
        }
        return lines
    }

    private static func state(named name: String) -> ListeningController.Status? {
        let japanese = Locale(identifier: "ja-JP"), english = Locale.Language(identifier: "en")
        switch name {
        case "model": return .needsModel(japanese)
        case "downloading": return .downloading(japanese, 0.42)
        case "translation": return .needsTranslation(japanese, english)
        case "data": return .needsMobileData
        case "unknown": return .languageUnknown
        case "unsure": return .unsure(japanese)
        case "starting": return .starting
        case "failed": return .failed
        default: return nil
        }
    }
}
#endif
