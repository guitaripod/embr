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
