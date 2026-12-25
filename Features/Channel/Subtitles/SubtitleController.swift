import AVFoundation
import Combine
import EmbrCore
import MediaAccessibility
import MidgarCore
import UIKit

/// The subtitles of one player: what the viewer chose, the lines on the picture as they are said, and the line that says
/// what is missing. It asks its page ten times a second where the picture is, in time and in the window, and only while
/// subtitles are on.
@MainActor
final class SubtitleController {
    let listening: ListeningController
    let languages: ListeningLanguages
    let store: SettingsStore
    let looks: SubtitleLookStore
    private(set) weak var page: VideoViewController?

    /// What the hosting page lays over the picture, in the window's coordinates, for the subtitles to stay clear of.
    var obstacles: () -> [CGRect] = { [] }
    /// What stands in for the picture on the hosting page while there is none, and the button a card opens at there.
    struct Bar {
        let view: UIView
        let button: UIView
    }

    var barWithoutPicture: () -> Bar? = { nil }
    /// The name the viewer's correction of the spoken language is kept under.
    private(set) var channel: String?
    /// When the page's live stream began, on the stream's clock, as far as the hosting page knows.
    var streamStart: () -> Double? = { nil }
    /// What a moment of the stream is shared as; nil where nobody else can watch it.
    var pageToShare: (Double) -> SharePage? = { _ in nil }
    private(set) var choice = SubtitleChoice.off
    /// What the words are written in: the subtitles' choice, or the list's own while they are off.
    private var written = SubtitleChoice.off
    /// The choice subtitles had on this page before they were turned off.
    private var previous: SubtitleChoice?
    /// Whether the list of what was said is open, for which the page listens as it does for subtitles.
    private(set) var isListOpen = false
    /// The viewer reads the list in the streamer's own words, since the translation is not on the device.
    private var listsAsSpoken = false
    /// The page open beside the picture: the list, or the look of the subtitles.
    weak var card: PictureCard?

    /// Whether the viewer is choosing how subtitles look, for which a sample stands in while nobody says anything.
    private var isDressing = false

    private let view = SubtitleView()
    private let pill = PlayerPill()
    /// One line of news at the end of the picture the subtitles are not at, the moment of the stream it goes, and what a
    /// tap on it does.
    private let news = PlayerPill()
    private var newsUntil: Double?
    private var newsAction: (() -> Void)?
    private var stage = SubtitleStage()
    private var setting: Setting?
    private(set) var style = SubtitleStyle.system()
    /// How the words are written, for what shows them to be written anew when it changes.
    private(set) var wording = Wording()
    private var clock: Timer?
    private var askedAt: Date?
    private var pillSince: Date?
    private var hasShownLine = false
    var isSeen = true
    /// The words on their way to the player while the picture floats.
    var floating: FloatingSubtitles?
    /// What the player played when captions were got ready for it.
    weak var readiedItem: AVPlayerItem?
    private var isBringingTranslation = false
    /// The viewer gave up Hyper Low Latency on this stream, so that subtitles come in time.
    private(set) var waitsForWords = false
    /// The viewer would rather read late than play farther behind live.
    private(set) var declinesDelay = false
    private var cancellables = Set<AnyCancellable>()

    /// The language a line is read in, nil for the one it was said in, and the words masked in either.
    struct Wording: Equatable {
        var language: String?
        var filter = ContentFilter(includeDefaultList: false)
        var spokenFilter = ContentFilter(includeDefaultList: false)
    }

    /// What the pages' breaks depend on.
    private struct Setting: Equatable {
        let width: CGFloat
        let points: CGFloat
        let style: SubtitleStyle
        let wording: Wording
    }

    private static let tick: TimeInterval = 0.1
    private static let rows = 2
    /// The lowest picture subtitles can be read on.
    static let lowestPicture: CGFloat = 120
    /// A picture lower than this has room for fewer rows.
    private static let lowPicture: CGFloat = 260
    private static let pillInset: CGFloat = 10
    /// Over the player's controls a notice stands in the clear edge they have above them, which leaves the buttons in the
    /// middle of a low picture room over it.
    private static let pillInsetOverControls: CGFloat = -6
    /// How long what is missing is said over the picture before it waits for the player's controls.
    private static let pillStay: TimeInterval = 9
    /// How long an answer to the viewer's own choice may take to be one.
    private static let answerTime: TimeInterval = 14

    init(
        page: VideoViewController, listening: ListeningController, languages: ListeningLanguages = .shared, store: SettingsStore = .shared,
        looks: SubtitleLookStore = .shared
    ) {
        self.page = page
        self.listening = listening
        self.languages = languages
        self.store = store
        self.looks = looks
        for part in [view, pill, news] { page.view.addSubview(part) }
        news.accessibilityIdentifier = "player.news"
        pill.addAction(UIAction { [weak self] _ in self?.answer() }, for: .primaryActionTriggered)
        news.addAction(UIAction { [weak self] _ in self?.takeUpNews() }, for: .primaryActionTriggered)
        listening.isRead = { [weak self] in self?.isSeen ?? true }
        page.overlay.captionButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] show in
            Task { @MainActor in show(await self?.menuElements() ?? []) }
        }])
        observe()
        if case .live(let login) = page.source { setChannel(login) }
        dress()
        settle()
        page.overlay.setCaptions(available: page.tellsTime)
    }

    /// Whose words these are, for what the viewer said about their language before.
    func setChannel(_ login: String) {
        channel = login
        if let known = SpokenLanguageStore.shared.language(of: login) { listening.setChosenLanguage(known) }
        #if DEBUG
        poseForScreenshotIfAsked()
        #endif
    }

    /// The languages the viewer reads, their own first.
    static var viewerLanguages: [String] {
        Locale.preferredLanguages.map { Locale.Language(identifier: $0).minimalIdentifier }
    }

    private func observe() {
        listening.languageChanges
            .merge(with: store.changes.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.settle() }
            .store(in: &cancellables)
        store.changes.map(\.hyperLowLatencyEnabled)
            .prepend(store.current.hyperLowLatencyEnabled)
            .removeDuplicates().dropFirst().filter { $0 }
            .sink { [weak self] _ in self?.waitsForWords = false }
            .store(in: &cancellables)
        listening.status
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.statusChanged(to: status) }
            .store(in: &cancellables)
        listening.needed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.keepDistance() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: Notification.Name(kMACaptionAppearanceSettingsChangedNotification as String))
            .map { _ in () }
            .merge(with: looks.changes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.dress() }
            .store(in: &cancellables)
    }

    private func dress() {
        style = .dressed(in: looks.look(for: page))
        endFloatingWords()
    }

    /// Writes what the viewer picked on this stream, and on every one of its kind.
    func choose(_ choice: SubtitleChoice) {
        Haptics.selection()
        if choice == .off, self.choice != .off { previous = self.choice }
        askedAt = choice == .off ? nil : Date()
        hasShownLine = false
        var preferences = store.current.subtitlePreferences
        preferences.choose(choice, for: listening.spokenLanguage, reading: Self.viewerLanguages)
        store.update { $0.subtitles = preferences }
        MidgarLog.info("subtitles: \(choice.stored ?? "off") on a stream in \(listening.spokenLanguage ?? "no language known")", category: .listening)
        settle()
        if choice != .off { listening.allowModel() }
    }

    /// Turns subtitles off, or back on as they were on this page before.
    func toggle() {
        choose(choice == .off ? previous ?? usualChoice : .off)
    }

    /// The viewer's language on a foreign stream, the words as spoken on one they understand.
    private var usualChoice: SubtitleChoice {
        guard !SubtitlePreferences.isRead(listening.spokenLanguage, by: Self.viewerLanguages), let own = Self.viewerLanguages.first else { return .asSpoken }
        return .translated(own)
    }

    /// The list opens or closes. Without subtitles it is written in the viewer's language.
    func setListOpen(_ open: Bool) {
        guard open != isListOpen else { return }
        isListOpen = open
        settle()
    }

    /// The sheet for the subtitles' look opens or closes over the picture.
    func setDressing(_ dressing: Bool) {
        guard dressing != isDressing else { return }
        isDressing = dressing
        settle()
    }

    /// The viewer reads the list in the streamer's own words rather than download a translation.
    func listAsSpoken() {
        Haptics.selection()
        listsAsSpoken = true
        settle()
    }

    /// Whether the list can be read as spoken while its translation is not on the device.
    var offersAsSpoken: Bool {
        guard case .needsTranslation = listening.status.value else { return false }
        return choice == .off && isListOpen
    }

    /// The viewer says which language the streamer speaks, or nil to go by Twitch again.
    func correctLanguage(_ identifier: String?) {
        Haptics.selection()
        askedAt = Date()
        if let channel { SpokenLanguageStore.shared.set(identifier, for: channel) }
        listening.trustLanguage(identifier != nil)
        listening.setChosenLanguage(identifier)
        if choice != .off { listening.allowModel() }
    }

    func setUsesMobileData(_ on: Bool) {
        store.update { settings in
            var preferences = settings.subtitlePreferences
            preferences.onMobileData = on ? true : nil
            settings.subtitles = preferences
        }
    }

    /// Whether this stream plays in Hyper Low Latency, which gets to the words before the device has written them, or
    /// would if the viewer did not wait for them.
    var offersWait: Bool { choice != .off && (waitsForWords || page?.playingLatency == .hyper) }

    /// Leaves Hyper Low Latency on this stream for as long as it is open, or goes back to it.
    func setWaitsForWords(_ waits: Bool) {
        guard waits != waitsForWords, let page else { return }
        Haptics.selection()
        waitsForWords = waits
        MidgarLog.info("subtitles: \(waits ? "waits for the words" : "back to Hyper")", category: .listening)
        page.switchLatency(to: page.requestedLatency)
    }

    /// How many seconds farther behind live than by itself the stream plays for its subtitles, or would if the viewer let
    /// it; nil when this device writes them fast enough.
    var delay: Int? {
        guard choice != .off, listening.status.value.bringsWords, let player = page?.player as? HLSVideoPlayer, player.keepsDistance else { return nil }
        let added = player.pace.added(for: listening.needed.value)
        return added < 0.5 ? nil : Int(added.rounded())
    }

    func setDeclinesDelay(_ declines: Bool) {
        guard declines != declinesDelay else { return }
        Haptics.selection()
        declinesDelay = declines
        MidgarLog.info("subtitles: \(declines ? "come as they can" : "wait for the words")", category: .listening)
        keepDistance()
    }

    /// Has the picture play as far behind live as the words need it, for as long as there are words.
    private func keepDistance() {
        let isWorthIt = choice != .off && !declinesDelay && listening.status.value.bringsWords
        (page?.player as? HLSVideoPlayer)?.need(isWorthIt ? listening.needed.value : nil)
    }

    /// Says something over the picture until the picture gets to `moment`. False when there is no picture to say it on.
    @discardableResult
    func announce(_ text: String, symbol: String, until moment: Double, action: (() -> Void)? = nil) -> Bool {
        guard page?.subtitlePicture != nil else { return false }
        news.show(PlayerPill.Content(text: text, symbol: symbol, isAction: action != nil))
        newsAction = action
        newsUntil = moment
        startClock()
        tick()
        return true
    }

    private func takeUpNews() {
        let action = newsAction
        endNews()
        action?()
    }

    private func endNews() {
        newsUntil = nil
        newsAction = nil
        news.show(nil)
    }

    /// The picture is on its way to another part of the stream, where lines turn their pages by the words alone.
    func pictureMoved() {
        stage.removeAll()
        endNews()
    }

    func stop() {
        endNews()
        stopClock()
    }

    private func settle() {
        guard listening.knowsLanguage else { return }
        let preferences = store.current.subtitlePreferences
        let next = preferences.choice(for: listening.spokenLanguage, reading: Self.viewerLanguages)
        if next != choice {
            choice = next
            stage.removeAll()
        }
        written = next != .off || !isListOpen ? next : listsAsSpoken ? .asSpoken : previous ?? usualChoice
        let spoken = contentFilter(for: listening.spokenLanguage ?? "en", preferences)
        if case .translated(let identifier) = written {
            let language = Locale.Language(identifier: identifier)
            wording = Wording(language: language.minimalIdentifier, filter: contentFilter(for: identifier, preferences), spokenFilter: spoken)
            listening.setTarget(language)
        } else {
            wording = Wording(language: nil, filter: spoken, spokenFilter: spoken)
            listening.setTarget(nil)
        }
        listening.need(.subtitles, next != .off)
        listening.need(.list, isListOpen)
        page?.overlay.setCaptions(on: next != .off)
        settleOwnCaptions()
        keepDistance()
        next == .off && newsUntil == nil && !isDressing ? stopClock() : startClock()
    }

    /// The stream's own captions stay for whoever has them on in iOS until there are words of ours to read, and wherever
    /// ours cannot be drawn: on a TV, in the floating bar's thumbnail, or over other apps when the player has no place for them.
    private func settleOwnCaptions() {
        guard let page, let player = page.player as? HLSVideoPlayer else { return }
        let canDraw = page.isPiPActive ? player.floatsWithChat || floating?.canDraw == true : page.subtitlePicture != nil && !page.isPlayingExternally
        player.withholdsOwnCaptions = choice != .off && listening.status.value == .listening && canDraw
    }

    private func contentFilter(for language: String, _ preferences: SubtitlePreferences) -> ContentFilter {
        let slurs = preferences.hidesSlurs ? SpokenSlurs.terms(for: language) : []
        return ContentFilter(userTerms: slurs + store.current.mutedKeywordList, includeDefaultList: false)
    }

    /// Whether a line is read in another language than it was said in.
    func isTranslated(_ line: SpokenLine) -> Bool {
        wording.language != nil && line.translation?.language == wording.language
    }

    /// The words of a line as the viewer reads them, with what they do not want to read as dots.
    func text(of line: SpokenLine) -> String {
        isTranslated(line) ? wording.filter.masking(line.text(in: wording.language)) : spokenText(of: line)
    }

    /// The same for the words as they were spoken.
    func spokenText(of line: SpokenLine) -> String {
        wording.spokenFilter.masking(line.spoken)
    }

    private func statusChanged(to status: ListeningController.Status) {
        settleOwnCaptions()
        keepDistance()
        pillSince = Date()
        pill.menu = nil
        pill.showsMenuAsPrimaryAction = false
        if status.asksForLanguage {
            pill.showsMenuAsPrimaryAction = true
            pill.menu = spokenLanguageMenu
        }
        if case .untranslatable = status, isListOpen, choice == .off, !listsAsSpoken {
            listsAsSpoken = true
            settle()
        }
        if case .needsTranslation(let spoken, let target) = status, wasJustAsked { bringTranslation(from: spoken, to: target) }
        tick()
    }

    private var wasJustAsked: Bool {
        askedAt.map { Date().timeIntervalSince($0) < Self.answerTime } ?? false
    }

    /// Does what the page's note about something missing offers.
    func answer() {
        Haptics.selection()
        askedAt = Date()
        switch listening.status.value {
        case .needsMobileData: setUsesMobileData(true)
        case .needsTranslation(let spoken, let target): bringTranslation(from: spoken, to: target)
        case .needsModel: listening.allowModel()
        case .failed: listening.settle()
        default: break
        }
    }

    private func bringTranslation(from spoken: Locale, to target: Locale.Language) {
        guard !isBringingTranslation, let page, page.view.window != nil else { return }
        isBringingTranslation = true
        Task { [weak self] in
            let brought = await TranslationDownloader.shared.download(from: spoken.language, to: target, over: self?.card ?? page)
            guard let self else { return }
            self.isBringingTranslation = false
            self.askedAt = brought ? Date() : nil
            if brought { self.listening.settle() }
        }
    }

    private func startClock() {
        guard clock == nil else { return }
        let timer = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    private func stopClock() {
        landFloatingPicture()
        clock?.invalidate()
        clock = nil
        view.isHidden = true
        pill.show(nil)
        page?.overlay.keepMiddleClear(of: nil)
    }

    private func tick() {
        guard clock != nil, let page else { return }
        if !page.isPiPActive { landFloatingPicture() }
        guard let picture = page.subtitlePicture else {
            isSeen = false
            view.isHidden = true
            pill.show(nil)
            news.show(nil)
            if page.isPiPActive { followFloatingPicture(on: page) }
            return settleOwnCaptions()
        }
        isSeen = true
        settleOwnCaptions()
        let preferences = store.current.subtitlePreferences
        let onTop = preferences.atTop == true, isWriting = choice != .off || isDressing
        let taken = taken(in: page), controls = page.overlay.controlFrames.map { page.view.convert($0, from: page.overlay) }
        let raised = room(on: picture, in: page, clearOf: taken + controls), open = room(on: picture, in: page, clearOf: taken)
        let room = page.overlay.controlsVisible ? raised : open
        let points = min(Self.typeSize(on: picture.height, style: style) * preferences.textScale, SubtitleRoom.largestType(in: open.width))
        let notice = isWriting && !isDressing && !page.overlay.isScrubbing ? pillContent : nil
        pill.show(notice)
        let written: CGRect? = if notice != nil {
            frame(of: pill, in: raised, onTop: onTop, overControls: true)
        } else if isWriting {
            written(in: raised, onTop: onTop, points: points, picture: picture)
        } else {
            newsUntil == nil ? nil : frame(of: news, in: raised, onTop: !onTop, overControls: true)
        }
        page.overlay.keepMiddleClear(of: written.map { page.view.convert($0, to: page.overlay) })
        followNews(at: page.pictureTime, in: room, onTop: !onTop, besides: isWriting ? written?.height ?? 0 : 0)
        view.isHidden = !isWriting || page.overlay.isScrubbing || notice != nil
        guard isWriting, !page.overlay.isScrubbing else { return }
        if listening.status.value == .listening || notice == nil {
            drawLines(at: page.pictureTime, points: points, in: room, onTop: onTop, picture: picture, page: page)
        }
        if notice != nil { place(pill, in: room, onTop: onTop) }
        getReadyToFloat(from: page)
    }

    /// Takes the news away once the picture is past it. Where the player's controls leave no room for it besides `written`
    /// points of subtitles it waits until they are gone.
    private func followNews(at time: Double?, in room: CGRect, onTop: Bool, besides written: CGFloat) {
        guard let newsUntil else { return }
        if let time, time > newsUntil {
            endNews()
            if choice == .off, !isDressing { stopClock() }
        } else {
            place(news, in: room, onTop: onTop)
            news.isHidden = page?.overlay.controlsVisible == true && room.height < written + news.frame.height + 3 * Self.pillInset
        }
    }

    /// Type that reads alike on every picture: 15 points on a phone held upright, 28 on an iPad's whole screen.
    static func typeSize(on height: CGFloat, style: SubtitleStyle) -> CGFloat {
        min(max(8 + 0.0298 * height, 13), 34) * style.size
    }

    /// The part of the picture the subtitles may use: its foot as wide as the player, clear of what lies over the picture.
    private func room(on picture: CGRect, in page: VideoViewController, clearOf taken: [CGRect]) -> CGRect {
        let safe = page.view.bounds.inset(by: page.view.safeAreaInsets), sides = isBetweenCorners(picture, of: page) ? picture : safe
        let foot = CGRect(x: sides.minX, y: max(picture.minY, safe.minY), width: sides.width, height: min(picture.maxY, safe.maxY) - max(picture.minY, safe.minY))
        return SubtitleRoom.centered(SubtitleRoom.room(in: foot, clearOf: taken), on: picture.midX)
    }

    /// Whether the picture stands at the edge of a closed iPhone Duo held sideways, between the corners one of which holds the
    /// camera, where the words keep to the middle of the picture instead of the safe area beside the camera.
    private func isBetweenCorners(_ picture: CGRect, of page: VideoViewController) -> Bool {
        guard VerticalBar.isPresent(in: page.traitCollection), let window = page.view.window else { return false }
        return VerticalBar.passesCorners(page.view.convert(picture, to: window), of: window.bounds)
    }

    /// What the hosting page lays over the picture, in the page's coordinates.
    private func taken(in page: VideoViewController) -> [CGRect] {
        var taken = obstacles().map { page.view.convert($0, from: page.view.window) }
        if let card, card.view.window != nil { taken.append(page.view.convert(card.view.bounds, from: card.view)) }
        return taken
    }

    /// The part of `room` a full page of subtitles takes.
    private func written(in room: CGRect, onTop: Bool, points: CGFloat, picture: CGRect) -> CGRect {
        let height = SubtitlePainter.height(ofRows: Self.rows, style: style, points: points), inset = Self.inset(on: picture)
        return CGRect(x: room.minX, y: onTop ? room.minY + inset : room.maxY - inset - height, width: room.width, height: height)
    }

    /// How far from the edge of its room a subtitle stands.
    private static func inset(on picture: CGRect) -> CGFloat {
        max(6, picture.height * 0.035)
    }

    private func drawLines(at time: Double?, points: CGFloat, in room: CGRect, onTop: Bool, picture: CGRect, page: VideoViewController) {
        guard let time else { return view.show(SubtitlePainter(blocks: [], style: style, points: points)) }
        let width = min(room.width - points * 2, points * 24).rounded(.down)
        let typesetter = typesetter(width: width, points: points)
        let rowLimit = picture.height >= Self.lowPicture ? 4 : page.overlay.controlsVisible ? Self.rows : 3
        var blocks = choice == .off ? [] : stage.blocks(of: listening.listener.ledger, at: time, setting: typesetter, rowLimit: rowLimit) { [self] in text(of: $0) }
        if !blocks.isEmpty, !hasShownLine {
            hasShownLine = true
            MidgarSignals.noteFeature("subtitles")
            looks.visitBegan(page)
            offerWait(at: time)
        }
        if blocks.isEmpty, isDressing { blocks = [Self.sample(at: time, setting: typesetter)] }
        let painter = SubtitlePainter(blocks: blocks, style: style, points: points)
        let size = painter.size, inset = Self.inset(on: picture) - painter.bleed
        let place = CGRect(
            x: (room.midX - size.width / 2).rounded(), y: (onTop ? room.minY + inset : room.maxY - inset - size.height).rounded(),
            width: size.width, height: size.height
        )
        move(view, to: place, gently: painter == view.painter)
        view.show(painter)
    }

    private func typesetter(width: CGFloat, points: CGFloat) -> SubtitleTypesetter {
        let next = Setting(width: width, points: points, style: style, wording: wording)
        if next != setting {
            setting = next
            stage.removeAll()
        }
        let font = style.font(of: points)
        return SubtitleTypesetter(width: width, rows: Self.rows) { ($0 as NSString).size(withAttributes: [.font: font]).width }
    }

    /// What stands on a picture drawn elsewhere at `time`.
    func painter(at time: Double, points: CGFloat, width: CGFloat, rowLimit: Int) -> SubtitlePainter {
        let typesetter = typesetter(width: width.rounded(.down), points: points)
        let blocks = stage.blocks(of: listening.listener.ledger, at: time, setting: typesetter, rowLimit: rowLimit) { [self] in text(of: $0) }
        return SubtitlePainter(blocks: blocks, style: style, points: points)
    }

    /// Tells a viewer who turned subtitles on in Hyper Low Latency why they come late, and what helps.
    private func offerWait(at time: Double) {
        guard wasJustAsked, page?.playingLatency == .hyper else { return }
        announce(SubtitleCopy.wordsLate, symbol: "hourglass", until: time + Self.pillStay) { [weak self] in self?.setWaitsForWords(true) }
    }

    /// What stands on the picture while the viewer chooses a look and the streamer says nothing.
    private static func sample(at time: Double, setting typesetter: SubtitleTypesetter) -> SubtitleStage.Block {
        let rows = typesetter.pages(of: SubtitleCopy.sample, from: 0, to: 1).first?.rows ?? []
        return SubtitleStage.Block(line: -1, rows: rows, said: time.truncatingRemainder(dividingBy: 3) / 2.4)
    }

    private func place(_ pill: PlayerPill, in room: CGRect, onTop: Bool) {
        move(pill, to: frame(of: pill, in: room, onTop: onTop, overControls: page?.overlay.controlsVisible == true), gently: true)
    }

    private func frame(of pill: PlayerPill, in room: CGRect, onTop: Bool, overControls: Bool) -> CGRect {
        let size = pill.fitted(in: room.width - 24)
        let y = onTop ? room.minY + Self.pillInset : room.maxY - (overControls ? Self.pillInsetOverControls : Self.pillInset) - size.height
        return CGRect(x: (room.midX - size.width / 2).rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    private var pillContent: PlayerPill.Content? {
        let status = listening.status.value
        if status == .listening, wasJustAsked, !hasShownLine { return SubtitleCopy.pill(for: .starting, asked: true) }
        guard let content = SubtitleCopy.pill(for: status, asked: wasJustAsked) else { return nil }
        if case .downloading = status { return content }
        let isNew = pillSince.map { Date().timeIntervalSince($0) < Self.pillStay } ?? false
        return isNew || page?.overlay.controlsVisible == true ? content : nil
    }

    /// Follows the controls up and down in their own time; a new line is simply where it belongs.
    private func move(_ view: UIView, to frame: CGRect, gently: Bool) {
        guard view.frame != frame else { return }
        guard gently, view.frame.size == frame.size, view.alpha > 0, !view.isHidden else {
            view.frame = frame
            return
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) { view.frame = frame }
    }
}
