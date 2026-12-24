import Testing
import UIKit

@testable import Embr

/// What long languages ask of the smallest iPhone: titles, values, names and links that keep their words whole.
@MainActor
@Suite struct NarrowScreenTests {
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
        tiles.forEach { row.addArrangedSubview($0) }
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
        tiles.forEach { row.addArrangedSubview($0) }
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
        #expect(title.bounds.width < 260)
        band.show(.adSoon(at: now.addingTimeInterval(40)), now: now, canModerate: true)
        band.layoutIfNeeded()
        #expect(title.bounds.width > 300)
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

    @Test(arguments: ["da", "de", "en", "es", "fi", "fr", "is", "it", "ja", "ko", "nb", "pl", "pt-BR", "sv", "zh-Hans", "zh-Hant"])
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
}

private extension UIView {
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
