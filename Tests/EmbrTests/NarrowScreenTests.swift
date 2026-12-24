import EmbrCore
import Testing
import UIKit

@testable import Embr

/// What long languages ask of the smallest iPhone: titles, values, names and links that keep their words whole.
@MainActor
@Suite struct NarrowScreenTests {
    private nonisolated static let languages = ["da", "de", "en", "es", "fi", "fr", "is", "it", "ja", "ko", "nb", "pl", "pt-BR", "sv", "zh-Hans", "zh-Hant"]

    @Test func aSettingAndItsValueKeepOneLineWhileBothFit() {
        #expect(SettingsValueShare.widest(room: 300, title: 100, word: 60) == 188)
        #expect(SettingsValueShare.widest(room: 300, title: 20, word: 20) == 268)
    }

    @Test func aLongValueWrapsBeforeAWordOfTheTitleIsBroken() {
        #expect(SettingsValueShare.widest(room: 240, title: 200, word: 90) == 120)
        #expect(SettingsValueShare.widest(room: 240, title: 200, word: 130) == 98)
        #expect(SettingsValueShare.widest(room: 200, title: 190, word: 180) == SettingsValueShare.least)
    }

    @Test func aValueTakesMoreLinesWithinItsShare() {
        let button = SettingsValueButton(configuration: .plain())
        button.configuration?.title = "Vollbild-Chat ein- oder ausblenden"
        let natural = button.intrinsicContentSize
        button.widest = 120
        #expect(button.intrinsicContentSize.width <= 120)
        #expect(button.intrinsicContentSize.height > natural.height + 10)
        button.widest = natural.width
        #expect(button.intrinsicContentSize == natural)
    }

    @Test(arguments: [("Fenster", "Immer", true), ("Umfragen und Vorhersagen", "Öffnen, dann einklappen", false), ("Doppeltippen", "Chat ein- oder ausblenden", false)])
    func aValueWithAWordTooLongForItsPlaceStandsUnderItsTitle(title: String, value: String, fits: Bool) throws {
        var arrows = UIButton.Configuration.plain()
        arrows.image = UIImage(systemName: "chevron.up.chevron.down")
        let button = SettingsValueButton(configuration: arrows)
        button.words = value
        var content = UIListContentConfiguration.subtitleCell()
        content.text = title
        content.secondaryText = "Was er bedeutet"
        let cell = SettingsRowCell(frame: CGRect(x: 0, y: 0, width: 230, height: 44))
        cell.show(content, value: button)
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        attributes.size = CGSize(width: 230, height: 44)
        for _ in 0..<2 { _ = cell.preferredLayoutAttributesFitting(attributes) }
        let shown = try #require(cell.contentConfiguration as? UIListContentConfiguration)
        #expect(button.configuration?.title == (fits ? value : nil))
        #expect((shown.secondaryAttributedText?.string ?? shown.secondaryText) == (fits ? "Was er bedeutet" : value + "\nWas er bedeutet"))
        attributes.size.width = 700
        _ = cell.preferredLayoutAttributesFitting(attributes)
        #expect(button.configuration?.title == value)
        #expect((cell.contentConfiguration as? UIListContentConfiguration)?.secondaryText == "Was er bedeutet")
    }

    /// In large letters a value broken into three lines beside its title is set under it. Letters of the usual size keep the two
    /// beside each other.
    @Test(arguments: [(UIContentSizeCategory.large, true), (.extraExtraExtraLarge, false)])
    func aValueOfSeveralLinesStandsUnderItsTitleInLargeLetters(size: UIContentSizeCategory, beside: Bool) throws {
        var arrows = UIButton.Configuration.plain()
        arrows.image = UIImage(systemName: "chevron.up.chevron.down")
        let button = SettingsValueButton(configuration: arrows)
        button.words = "Öffnen, dann einklappen"
        var content = UIListContentConfiguration.subtitleCell()
        content.text = "Neue Umfragen und Vorhersagen"
        content.secondaryText = "Wie die Karte über dem Chat erscheint"
        let cell = SettingsRowCell(frame: CGRect(x: 0, y: 0, width: 290, height: 44))
        cell.traitOverrides.preferredContentSizeCategory = size
        cell.traitOverrides.horizontalSizeClass = .compact
        cell.updateTraitsIfNeeded()
        cell.show(content, value: button)
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        attributes.size = CGSize(width: 290, height: 44)
        for _ in 0..<2 { _ = cell.preferredLayoutAttributesFitting(attributes) }
        #expect((button.configuration?.title != nil) == beside)
    }

    @Test func theShelfsNameStaysAndItsMainActionGivesUpItsWord() {
        let header = LibraryHeaderView(frame: CGRect(x: 0, y: 0, width: 288, height: 44))
        let play = LibraryHeaderView.pill(title: "Abspielen", symbol: "play.fill") {}
        play.accessibilityLabel = "Alle abspielen"
        header.configure(title: "Gesicherte Clips", count: 14, buttons: [
            play, LibraryHeaderView.button(symbol: "shuffle", label: "Zufall"), LibraryHeaderView.button(symbol: "arrow.up.arrow.down", label: "Sortieren"),
        ], alignsWithMargins: true)
        header.layoutIfNeeded()
        #expect(play.configuration?.title == nil)
        #expect(play.accessibilityLabel == "Alle abspielen")
        header.frame.size.width = 420
        header.layoutIfNeeded()
        #expect(play.configuration?.title == "Abspielen")
    }

    @Test func linksGoOnInTheNextLineAndStandInTheMiddle() {
        let links = [120, 100, 90].map { FixedView(CGSize(width: $0, height: 30)) }
        let row = WrappingRow(links, spacing: 10, lineSpacing: 4)
        row.frame = CGRect(x: 0, y: 0, width: 250, height: 200)
        row.layoutIfNeeded()
        #expect(links.map(\.frame) == [
            CGRect(x: 10, y: 0, width: 120, height: 30), CGRect(x: 140, y: 0, width: 100, height: 30), CGRect(x: 80, y: 34, width: 90, height: 30),
        ])
        #expect(row.intrinsicContentSize.height == 64)
        row.frame.size.width = 400
        row.layoutIfNeeded()
        #expect(Set(links.map(\.frame.minY)) == [0])
        #expect(row.intrinsicContentSize.height == 30)
    }

    @Test func theBeamsFormsStandFewerToALineWhereTheirNamesAreLong() {
        #expect(ChatBeamFormGrid.columns(in: 288, word: 64) == 4)
        #expect(ChatBeamFormGrid.columns(in: 288, word: 83) == 3)
        #expect(ChatBeamFormGrid.columns(in: 370, word: 83) == 4)
        #expect(ChatBeamFormGrid.columns(in: 288, word: 160) == 2)
    }

    @Test func aNameKeepsItsWordsWholeAndGetsSmallerInstead() throws {
        let font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        let button = WholeWordsButton("Sonnenuntergang", configuration: .plain(), room: 300) { font }
        button.updateConfiguration()
        #expect(button.configuration?.attributedTitle?.uiKit.font == font)
        button.room = 92
        button.updateConfiguration()
        let smaller = try #require(button.configuration?.attributedTitle?.uiKit.font)
        #expect(("Sonnenuntergang" as NSString).size(withAttributes: [.font: smaller]).width <= 92)
        #expect(smaller.pointSize > 9.5)
    }

    @Test(arguments: [
        (["Followers", "Subs", "Gifted", "Bits", "Raiders"], CGFloat(311), true),
        (["Följare", "Prenumerationer", "Gåvor", "Bits", "Raidare"], 311, true),
        (["Seguidores", "Suscripciones", "Regaladas", "Bits", "Incursiones"], 311, false),
        (["Obserwujący", "Subskrypcje", "Podarowane", "Bity", "Najeźdźcy"], 311, false),
        (["Followers", "Subs", "Gifted", "Bits", "Raiders"], 256, true),
    ])
    func everyNumberOfAChannelsTotalsStaysWholeOverItsWord(words: [String], width: CGFloat, full: Bool) {
        let row = ActivityTotalsRow()
        let tiles = zip([7, 2, 10, 750, 312], words).map { ActivityTotalTile(value: $0, word: $1, tint: .white) }
        row.show(tiles)
        row.frame = CGRect(x: 0, y: 0, width: width, height: 48)
        row.layoutIfNeeded()
        row.layoutIfNeeded()
        #expect(tiles.allSatisfy { ($0.wordScale == 1) == full })
        #expect(Set(tiles.map(\.wordScale)).count == 1)
        for label in tiles.flatMap(\.arrangedSubviews) {
            #expect(label.bounds.width >= label.intrinsicContentSize.width - 0.5)
        }
    }

    @Test(arguments: [
        ["Miesiące subskrypcji", "Bity", "Podarowane", "Rozmiar raidu", "Streamy"], ["Måneder som abonnent", "Bits", "Givet", "Raidstørrelse", "Streams"],
        ["Mánuðir í áskrift", "Bitar", "Gefið", "Stærð innrásar", "Streymi"], ["Months Subbed", "Bits", "Gifted", "Raid Size", "Streams"],
    ])
    func aNameOfTwoWordsOverAPersonsNumberTakesTwoLines(words: [String]) throws {
        let row = ActivityTotalsRow()
        let tiles = zip([14, 12_500, 10, 312, 3], words).map { ActivityTotalTile(value: $0, word: $1, tint: .white, size: 20) }
        row.show(tiles)
        row.translatesAutoresizingMaskIntoConstraints = false
        let page = UIView(frame: CGRect(x: 0, y: 0, width: 315, height: 200))
        page.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: page.leadingAnchor), row.trailingAnchor.constraint(equalTo: page.trailingAnchor), row.topAnchor.constraint(equalTo: page.topAnchor),
        ])
        for _ in 0..<3 { page.layoutIfNeeded() }
        #expect(Set(tiles.map(\.frame.minY)) == [0])
        for (tile, text) in zip(tiles, words) {
            for case let label as UILabel in tile.arrangedSubviews {
                let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                #expect(needed.height <= label.bounds.height + 0.5 && needed.width <= label.bounds.width + 0.5, "\(text): \(needed) in \(label.bounds.size)")
            }
            let name = try #require(tile.arrangedSubviews.last as? UILabel)
            for word in text.split(separator: " ") {
                #expect((String(word) as NSString).size(withAttributes: [.font: name.font as Any]).width <= name.bounds.width + 0.5, "\(word) of \(text)")
            }
        }
    }

    @Test(arguments: [UIUserInterfaceSizeClass.compact, .regular])
    func aPageBringsItsOwnTitleOnlyWhereTheBarIsNarrow(width: UIUserInterfaceSizeClass) {
        let page = UIViewController()
        page.traitOverrides.horizontalSizeClass = width
        page.title = "Transmissão de exemplo"
        page.keepTitleWhole()
        #expect((page.navigationItem.titleView as? FittingTitleView)?.text == (width == .compact ? "Transmissão de exemplo" : nil))
        page.title = "Embr Studio"
        page.fitTitle()
        #expect((page.navigationItem.titleView as? FittingTitleView)?.text == (width == .compact ? "Embr Studio" : nil))
    }

    @Test func aNameOnAButtonOfItsOwnWidthGetsSmallerToo() throws {
        let font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        let button = WholeWordsButton("Hervorheben", configuration: .plain()) { font }
        button.frame = CGRect(x: 0, y: 0, width: 72, height: 60)
        button.layoutIfNeeded()
        button.updateConfiguration()
        let insets = try #require(button.configuration?.contentInsets)
        let smaller = try #require(button.configuration?.attributedTitle?.uiKit.font)
        #expect(("Hervorheben" as NSString).size(withAttributes: [.font: smaller]).width <= 72 - insets.leading - insets.trailing)
        button.words = "Mehr"
        button.updateConfiguration()
        #expect(button.configuration?.attributedTitle.map { String($0.characters) } == "Mehr")
        #expect(button.configuration?.attributedTitle?.uiKit.font == font)
    }

    @Test func aRowsWordsEndAtTheRowsMarginWhateverTheViewInsideLoses() throws {
        let row = ChatterCell(frame: CGRect(x: 0, y: 0, width: 375, height: 60))
        row.configure(ChatterCell.Model(
            name: "tobias_ward", nameColor: .label, picture: UIImage(), badges: [], when: "vor 19 s", line: "gg", lineIsQuote: true, stats: NSAttributedString()
        ), images: AppContainer.shared.images)
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 16)
        row.contentView.preservesSuperviewLayoutMargins = false
        row.contentView.directionalLayoutMargins = .zero
        row.layoutIfNeeded()
        let time = try #require(row.contentView.label(saying: "vor 19 s"))
        #expect(abs(time.convert(time.bounds, to: row).maxX - 359) < 0.5)
        row.directionalLayoutMargins.trailing = 40
        row.layoutIfNeeded()
        #expect(abs(time.convert(time.bounds, to: row).maxX - 335) < 0.5)
    }

    @Test func aStudioBandWithoutButtonsGivesItsWordsTheWholeWidth() throws {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.isHidden = false
        let band = StudioTopMomentView(scale: .phone)
        band.frame = CGRect(x: 0, y: 0, width: 343, height: 90)
        window.addSubview(band)
        let now = Date()
        band.show(.adSoon(at: now.addingTimeInterval(40)), now: now, canModerate: true)
        band.layoutIfNeeded()
        let title = try #require(band.label(saying: nil))
        #expect(title.bounds.width > 300)
        band.show(.away(300), now: now, canModerate: true)
        band.layoutIfNeeded()
        #expect(title.bounds.width < 290)
        band.show(.adSoon(at: now.addingTimeInterval(40)), now: now, canModerate: true)
        band.layoutIfNeeded()
        #expect(title.bounds.width > 300)
    }

    /// Studio's chat has no width at all for a moment while a phone stands up again, and the button on its band, one letter to
    /// a line by then, stayed that way.
    @Test func aStudioBandsButtonIsWholeAgainAfterItHadNoRoom() throws {
        let window = try Self.window(CGSize(width: 402, height: 400))
        let band = StudioTopMomentView(scale: .phone), now = Date()
        band.frame = CGRect(x: 0, y: 0, width: 362, height: 120)
        window.addSubview(band)
        band.show(.away(300), now: now, canModerate: true)
        band.layoutIfNeeded()
        let button = try #require(band.descendants(of: UIButton.self).first { !$0.isHidden }), fresh = button.bounds.size
        #expect(fresh.width > fresh.height)
        for room in [CGFloat(0), 60, 120] {
            band.frame.size.width = room
            band.layoutIfNeeded()
            band.frame.size.width = 362
            band.layoutIfNeeded()
            #expect(abs(button.bounds.width - fresh.width) < 1 && abs(button.bounds.height - fresh.height) < 1, "\(button.bounds.size) after \(room) points, \(fresh) before")
        }
    }

    /// Two buttons beside a warning's words left these one letter a line on a small iPhone.
    @Test(arguments: [UIContentSizeCategory.large, .extraExtraExtraLarge])
    func aStudioWarningHasItsButtonsUnderItsWordsInAPhonesChat(letters: UIContentSizeCategory) throws {
        let window = try Self.window(CGSize(width: 375, height: 400))
        window.traitOverrides.preferredContentSizeCategory = letters
        let band = StudioTopMomentView(scale: .phone)
        band.isNarrow = true
        band.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(band)
        NSLayoutConstraint.activate([band.widthAnchor.constraint(equalToConstant: 335), band.topAnchor.constraint(equalTo: window.topAnchor)])
        band.show(.spamWave, now: Date(), canModerate: true)
        window.layoutIfNeeded()
        let buttons = band.descendants(of: UIButton.self).filter { !$0.isHidden }.map { $0.convert($0.bounds, to: band) }
        let words = band.descendants(of: UILabel.self).filter { label in
            label.text?.isEmpty == false && !sequence(first: label.superview, next: { $0?.superview }).contains { $0 is UIButton }
        }
        #expect(buttons.count == 2 && words.count == 2)
        #expect(buttons.map(\.minY).min() ?? 0 >= words.map { $0.convert($0.bounds, to: band).maxY }.max() ?? .infinity)
        #expect(abs(buttons.reduce(0) { $0 + $1.width } + StudioScale.phone.spacing - 311) < 1, "\(buttons)")
        for label in words {
            #expect(label.bounds.width == 311 && label.bounds.height >= label.sizeThatFits(CGSize(width: 311, height: CGFloat.greatestFiniteMagnitude)).height - 1, "\(label.text ?? "")")
        }
    }

    @Test(arguments: languages)
    func everySegmentInASmallPhonesBarShowsItsWholeWord(language: String) throws {
        let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        for keys in [["Videos", "Clips", "Schedule"], ["AutoMod", "Requests", "Log"]] {
            let words = keys.map { bundle.localizedString(forKey: $0, value: nil, table: nil) }
            let page = UIViewController(), segments = UISegmentedControl(words: words)
            page.navigationItem.titleView = segments
            page.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done)
            let window = try Self.window(CGSize(width: 375, height: 667))
            window.rootViewController = UINavigationController(rootViewController: page)
            window.layoutIfNeeded()
            for word in words {
                let label = try #require(segments.label(saying: word), "\(language): \(word)")
                #expect(label.bounds.width >= label.intrinsicContentSize.width - 0.5, "\(language): \(word) in \(segments.bounds.width) points")
            }
        }
    }

    @Test func aChannelsNameIsCutOnlyOnceTheLiveMarkHasLeft() throws {
        let window = try Self.window(CGSize(width: 375, height: 200))
        let bar = MiniPlayerBarView()
        bar.isHidden = false
        bar.frame = CGRect(x: 0, y: 0, width: 375, height: 64)
        window.addSubview(bar)
        bar.setRewind(RewindDisplay(furthest: 240, behind: nil))
        var hidden: [Bool] = []
        for length in 4...25 {
            let words = String("quietpaperlanternharbours".prefix(length))
            bar.configure(name: words, title: "Glass Foundry")
            bar.layoutIfNeeded()
            let name = try #require(bar.label(saying: words))
            let mark = try #require(bar.view(calling: String(localized: "Live")))
            let isWhole = name.bounds.width >= name.intrinsicContentSize.width - 0.5
            #expect(isWhole || mark.isHidden, "\(words)")
            #expect(name.accessibilityValue == (mark.isHidden ? String(localized: "Live") : nil))
            hidden.append(mark.isHidden)
        }
        #expect(hidden.first == false && hidden.last == true)
        #expect(hidden == hidden.sorted { !$0 && $1 })
    }

    @Test(arguments: [CGFloat(280), 335, 353, 400], [(84, 17), (12_480, 212)])
    func whatAChatterDidHereIsToldInWholeWords(width: CGFloat, counts: (messages: Int, days: Int)) throws {
        let view = ChatterInsightView(images: AppContainer.shared.images)
        let long = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 12)))
        let window = try Self.window(CGSize(width: width + 40, height: 400))
        let page = UIViewController(), column = UIStackView(arrangedSubviews: [view, UILabel()])
        window.rootViewController = page
        column.axis = .vertical
        column.translatesAutoresizingMaskIntoConstraints = false
        page.view.addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: page.view.topAnchor),
            column.leadingAnchor.constraint(equalTo: page.view.leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(equalTo: page.view.trailingAnchor, constant: -20),
        ])
        for (messages, days) in [(1, 1), (counts.messages, counts.days)] {
            window.layoutIfNeeded()
            let insight = ChatterInsight(messageCount: messages, first: messages == 1 ? .now : long, last: .now, activeDays: days, topEmotes: [], partners: [])
            view.show(insight, since: nil, partial: messages > 1_000, catalog: EmoteCatalog(), accent: .white)
        }
        window.layoutIfNeeded()
        let smallest = width < 300 ? 0.62 : 0.95
        for caption in [String(localized: "Messages"), String(localized: "Days chatting"), String(localized: "First seen")] {
            let label = try #require(view.label(saying: caption))
            for word in caption.split(separator: " ") where label.numberOfLines == 1 || !word.unicodeScalars.contains(where: \.properties.isIdeographic) {
                let needed = (String(word) as NSString).size(withAttributes: [.font: label.font as Any]).width
                #expect(needed * max(smallest, 0.72) <= label.bounds.width, "\(word) in \(label.bounds.width)")
            }
            let lines = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height / label.font.lineHeight
            #expect(label.numberOfLines == 1 || lines < 2.5, "\(caption) in \(label.bounds.width)")
            let number = try #require((label.superview as? UIStackView)?.arrangedSubviews.first as? UILabel)
            #expect(number.bounds.width >= number.intrinsicContentSize.width * smallest, "\(number.text ?? "") in \(number.bounds.width)")
        }
    }

    @Test(arguments: [("de", 180, "vor 3 Min."), ("de", 7_200, "vor 2 Std."), ("pl", 18_000, "5 godz. temu"), ("pl", 180, "3 min temu"), ("en", 180, "3m ago")] as [(String, TimeInterval, String)])
    func noTimeAgoIsToldInALoneLetterThatCouldMeanTwoThings(language: String, seconds: TimeInterval, words: String) {
        let formatter = TimeAgo.formatter(.numeric, locale: Locale(identifier: language))
        #expect(formatter.localizedString(fromTimeInterval: -seconds).replacingOccurrences(of: "\u{00A0}", with: " ") == words)
    }

    @Test func noDotBetweenFactsLeadsALine() {
        #expect(["@lumenfox", "Partner"].dotted == "@lumenfox\u{00A0}· Partner")
        #expect(["LIVE"].dotted == "LIVE")
        let label = UILabel()
        label.font = .systemFont(ofSize: 12)
        label.numberOfLines = 0
        label.text = ["Clip von nimbusnick", "2,0K Aufrufe"].dotted
        let first = ("Clip von nimbusnick\u{00A0}·" as NSString).size(withAttributes: [.font: label.font as Any]).width.rounded(.up)
        #expect(label.sizeThatFits(CGSize(width: first + 1, height: .greatestFiniteMagnitude)).height < label.font.lineHeight * 2.5)
    }

    @Test(arguments: languages)
    func howLongAgoIsSaidInWordsAndNeverAsANegativeNumber(language: String) {
        for style in [RelativeDateTimeFormatter.DateTimeStyle.numeric, .named] {
            let formatter = TimeAgo.formatter(style, locale: Locale(identifier: language))
            for seconds: TimeInterval in [19, 60, 10_800, 432_000, 1_814_400, 17_280_000] {
                let words = formatter.localizedString(fromTimeInterval: -seconds)
                #expect(!["-", "−", "–"].contains { words.contains($0) }, "\(language): \(words)")
                #expect(words.contains { $0.isLetter }, "\(language): \(words)")
                #expect(words.count <= 16, "\(language): \(words)")
            }
        }
    }

    private static func window(_ size: CGSize) throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.frame = CGRect(origin: .zero, size: size)
        window.isHidden = false
        return window
    }
}

private extension UIView {
    /// The first view below this one that VoiceOver calls `name`.
    @MainActor func view(calling name: String) -> UIView? {
        subviews.lazy.compactMap { $0.accessibilityLabel == name && $0.isAccessibilityElement ? $0 : $0.view(calling: name) }.first
    }

    /// The first label below this view that says `text`, or the first with any words at all.
    @MainActor func label(saying text: String?) -> UILabel? {
        for view in subviews {
            if let label = view as? UILabel, let words = label.text, !words.isEmpty, text == nil || words == text { return label }
            if let found = view.label(saying: text) { return found }
        }
        return nil
    }
}

/// A view that always wants the same size.
@MainActor
private final class FixedView: UIView {
    private let wanted: CGSize

    init(_ size: CGSize) {
        wanted = size
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func sizeThatFits(_ size: CGSize) -> CGSize { wanted }
}
