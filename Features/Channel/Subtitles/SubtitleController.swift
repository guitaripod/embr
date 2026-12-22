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
    private(set) weak var page: VideoViewController?

    /// What the hosting page lays over the picture, in the window's coordinates, for the subtitles to stay clear of.
    var obstacles: () -> [CGRect] = { [] }
    /// The name the viewer's correction of the spoken language is kept under.
    var channel: String?
    private(set) var choice = SubtitleChoice.off

    private let view = SubtitleView()
    private let pill = PlayerPill()
    /// One line of news at the end of the picture the subtitles are not at, and the moment of the stream it goes.
    private let news = PlayerPill()
    private var newsUntil: Double?
    private var stage = SubtitleStage()
    private var setting: Setting?
    private var style = SubtitleStyle.system()
    private var filter = ContentFilter(includeDefaultList: false)
    private var clock: Timer?
    private var askedAt: Date?
    private var pillSince: Date?
    private var hasShownLine = false
    private var isSeen = true
    private var isBringingTranslation = false
    private var cancellables = Set<AnyCancellable>()

    /// What the pages' breaks depend on.
    private struct Setting: Equatable {
        let width: CGFloat
        let points: CGFloat
        let style: SubtitleStyle
        let filter: ContentFilter
    }

    private static let tick: TimeInterval = 0.1
    private static let rows = 2
    /// The lowest picture subtitles can be read on.
    static let lowestPicture: CGFloat = 120
    /// How long what is missing is said over the picture before it waits for the player's controls.
    private static let pillStay: TimeInterval = 9
    /// How long an answer to the viewer's own choice may take to be one.
    private static let answerTime: TimeInterval = 14

    init(page: VideoViewController, listening: ListeningController, languages: ListeningLanguages = .shared, store: SettingsStore = .shared) {
        self.page = page
        self.listening = listening
        self.languages = languages
        self.store = store
        if case .live(let login) = page.source { channel = login }
        for part in [view, pill, news] { page.view.addSubview(part) }
        news.accessibilityIdentifier = "player.news"
        pill.addAction(UIAction { [weak self] _ in self?.answerPill() }, for: .primaryActionTriggered)
        listening.isRead = { [weak self] in self?.isSeen ?? true }
        page.overlay.captionButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] show in
            Task { @MainActor in show(await self?.menuElements() ?? []) }
        }])
        if let channel, let known = SpokenLanguageStore.shared.language(of: channel) { listening.setChosenLanguage(known) }
        observe()
        #if DEBUG
        poseForScreenshotIfAsked()
        #endif
        settle()
        page.overlay.setCaptions(available: true)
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
        listening.status
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.statusChanged(to: status) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: Notification.Name(kMACaptionAppearanceSettingsChangedNotification as String))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.style = .system() }
            .store(in: &cancellables)
    }

    /// Writes what the viewer picked on this stream, and on every one of its kind.
    func choose(_ choice: SubtitleChoice) {
        Haptics.selection()
        askedAt = choice == .off ? nil : Date()
        hasShownLine = false
        var preferences = store.current.subtitlePreferences
        preferences.choose(choice, for: listening.spokenLanguage, reading: Self.viewerLanguages)
        store.update { $0.subtitles = preferences }
        MidgarLog.info("subtitles: \(choice.stored ?? "off") on a stream in \(listening.spokenLanguage ?? "no language known")", category: .listening)
        settle()
        if choice != .off { listening.allowModel() }
    }

    /// Turns subtitles off, or back on as they last were for this kind of stream: the viewer's language on a foreign
    /// stream, the words as spoken on one they understand.
    func toggle() {
        guard choice == .off else { return choose(.off) }
        let understood = SubtitlePreferences.isRead(listening.spokenLanguage, by: Self.viewerLanguages)
        choose(understood ? .asSpoken : Self.viewerLanguages.first.map(SubtitleChoice.translated) ?? .asSpoken)
    }

    /// The viewer says which language the streamer speaks, or nil to go by Twitch again.
    func correctLanguage(_ identifier: String?) {
        Haptics.selection()
        askedAt = Date()
        if let channel { SpokenLanguageStore.shared.set(identifier, for: channel) }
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

    /// Says something over the picture until the picture gets to `moment`. False when there is no picture to say it on.
    func announce(_ text: String, symbol: String, until moment: Double) -> Bool {
        guard page?.subtitlePicture != nil else { return false }
        news.show(PlayerPill.Content(text: text, symbol: symbol, isAction: false))
        newsUntil = moment
        startClock()
        tick()
        return true
    }

    /// The picture is on its way to another part of the stream, where lines turn their pages by the words alone.
    func pictureMoved() {
        stage.removeAll()
        newsUntil = nil
        news.show(nil)
    }

    func stop() {
        newsUntil = nil
        news.show(nil)
        stopClock()
    }

    private func settle() {
        guard listening.knowsLanguage else { return }
        let preferences = store.current.subtitlePreferences
        filter = ContentFilter(userTerms: hiddenWords(preferences), includeDefaultList: false)
        let next = preferences.choice(for: listening.spokenLanguage, reading: Self.viewerLanguages)
        if next != choice {
            choice = next
            stage.removeAll()
        }
        if case .translated(let language) = next { listening.setTarget(Locale.Language(identifier: language)) } else { listening.setTarget(nil) }
        listening.need(.subtitles, next != .off)
        page?.overlay.setCaptions(on: next != .off)
        next == .off ? stopClock() : startClock()
        if newsUntil != nil { startClock() }
    }

    private func hiddenWords(_ preferences: SubtitlePreferences) -> [String] {
        guard preferences.hidesSlurs else { return store.current.mutedKeywordList }
        let written: String
        if case .translated(let language) = choice { written = language } else { written = listening.spokenLanguage ?? "en" }
        return SpokenSlurs.terms(for: written) + store.current.mutedKeywordList
    }

    /// The words of a line as the viewer reads them, with what they do not want to read as dots.
    func text(of line: SpokenLine) -> String {
        filter.masking(line.text)
    }

    private func statusChanged(to status: ListeningController.Status) {
        pillSince = Date()
        pill.menu = nil
        pill.showsMenuAsPrimaryAction = false
        if status == .languageUnknown {
            pill.showsMenuAsPrimaryAction = true
            pill.menu = UIMenu(title: SubtitleCopy.streamerSpeaks, children: [UIDeferredMenuElement.uncached { [weak self] show in
                Task { @MainActor in show(await self?.spokenLanguageActions() ?? []) }
            }])
        }
        if case .needsTranslation(let spoken, let target) = status, wasJustAsked { bringTranslation(from: spoken, to: target) }
        tick()
    }

    private var wasJustAsked: Bool {
        askedAt.map { Date().timeIntervalSince($0) < Self.answerTime } ?? false
    }

    private func answerPill() {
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
            let brought = await TranslationDownloader.shared.download(from: spoken.language, to: target, over: page)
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
        clock?.invalidate()
        clock = nil
        view.isHidden = true
        pill.show(nil)
    }

    private func tick() {
        guard clock != nil, let page else { return }
        guard let picture = page.subtitlePicture else {
            isSeen = false
            view.isHidden = true
            pill.show(nil)
            news.show(nil)
            return
        }
        isSeen = true
        let preferences = store.current.subtitlePreferences
        let onTop = preferences.atTop == true
        let room = room(on: picture, in: page)
        followNews(at: page.pictureTime, in: room, onTop: !onTop)
        guard choice != .off else { return }
        let content = pillContent
        view.isHidden = content != nil
        if content == nil {
            let points = Self.typeSize(on: picture.height, style: style) * preferences.textScale
            drawLines(at: page.pictureTime, points: points, in: room, onTop: onTop, picture: picture)
        }
        pill.show(content)
        if content != nil { place(pill, in: room, onTop: onTop) }
    }

    /// Takes the news away once the picture is past it.
    private func followNews(at time: Double?, in room: CGRect, onTop: Bool) {
        guard let newsUntil else { return }
        if let time, time > newsUntil {
            self.newsUntil = nil
            news.show(nil)
            if choice == .off { stopClock() }
        } else {
            place(news, in: room, onTop: onTop)
        }
    }

    /// Type that reads alike on every picture: 15 points on a phone held upright, 28 on an iPad's whole screen.
    static func typeSize(on height: CGFloat, style: SubtitleStyle) -> CGFloat {
        min(max(8 + 0.0298 * height, 13), 34) * style.size
    }

    /// The part of the picture the subtitles may use: its foot as wide as the player, clear of the player's own controls
    /// and of what the page lays over the picture.
    private func room(on picture: CGRect, in page: VideoViewController) -> CGRect {
        let safe = page.view.bounds.inset(by: page.view.safeAreaInsets)
        let foot = CGRect(x: safe.minX, y: max(picture.minY, safe.minY), width: safe.width, height: min(picture.maxY, safe.maxY) - max(picture.minY, safe.minY))
        let window = page.view.window
        var taken = obstacles().map { page.view.convert($0, from: window) }
        taken += page.overlay.controlFrames.map { page.view.convert($0, from: page.overlay) }
        return SubtitleRoom.room(in: foot, clearOf: taken)
    }

    private func drawLines(at time: Double?, points: CGFloat, in room: CGRect, onTop: Bool, picture: CGRect) {
        guard let time else { return view.show(SubtitlePainter(blocks: [], style: style, points: points)) }
        let width = min(room.width - points * 2, points * 24).rounded(.down)
        let next = Setting(width: width, points: points, style: style, filter: filter)
        if next != setting {
            setting = next
            stage.removeAll()
        }
        let font = style.font(of: points)
        let typesetter = SubtitleTypesetter(width: width, rows: Self.rows) { ($0 as NSString).size(withAttributes: [.font: font]).width }
        let blocks = stage.blocks(of: listening.listener.ledger, at: time, setting: typesetter, rowLimit: picture.height < 260 ? 3 : 4) { [self] in text(of: $0) }
        if !blocks.isEmpty { hasShownLine = true }
        let painter = SubtitlePainter(blocks: blocks, style: style, points: points)
        let size = painter.size, inset = max(6, picture.height * 0.035) - painter.bleed
        let place = CGRect(
            x: (room.midX - size.width / 2).rounded(), y: (onTop ? room.minY + inset : room.maxY - inset - size.height).rounded(),
            width: size.width, height: size.height
        )
        move(view, to: place, gently: painter == view.painter)
        view.show(painter)
    }

    private func place(_ pill: PlayerPill, in room: CGRect, onTop: Bool) {
        let fitting = pill.sizeThatFits(CGSize(width: room.width - 24, height: 60))
        let size = CGSize(width: min(fitting.width, room.width - 24), height: fitting.height)
        let y = onTop ? room.minY + 10 : room.maxY - 10 - size.height
        move(pill, to: CGRect(x: (room.midX - size.width / 2).rounded(), y: y.rounded(), width: size.width, height: size.height), gently: true)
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
