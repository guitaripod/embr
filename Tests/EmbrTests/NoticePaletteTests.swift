import EmbrCore
import Testing
import UIKit

@testable import Embr

@Suite struct NoticePaletteTests {
    private static let looks = SupporterTheme.allCases.flatMap { theme in
        [UIUserInterfaceStyle.light, .dark].map { (theme, $0) }
    }

    @Test(arguments: looks) func everyToneReadsOnEveryPageAndOnItsOwnCard(theme: SupporterTheme, style: UIUserInterfaceStyle) {
        let traits = UITraitCollection(userInterfaceStyle: style)
        let palette = theme.palette(dark: style == .dark)
        for page in [palette.background, palette.surface] {
            let page = ChatStyle.Ink(page, traits: traits)
            for tone in NoticePalette.tones {
                let ink = ChatStyle.Ink(tone.color, traits: traits)
                let wash = tone.card.resolvedColor(with: traits)
                let card = page.mixed(with: ChatStyle.Ink(wash), amount: wash.cgColor.alpha)
                #expect(ink.contrast(with: page) >= 4.5)
                #expect(ink.contrast(with: card) >= 4.5)
            }
        }
    }

    @Test func aToneOverVideoStaysPastelInLightMode() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        for tone in NoticePalette.tones {
            #expect(tone.onDark.resolvedColor(with: light) == tone.color.resolvedColor(with: dark))
        }
    }

    @Test func onlyAChannelNoticeThatIsNewsWearsATone() {
        #expect(Theme.noticeColor(.sub) === NoticePalette.good.color)
        #expect(Theme.noticeColor(.raid) === NoticePalette.news.color)
        #expect(Theme.noticeColor(.bitsBadgeTier) === NoticePalette.prize.color)
        #expect(Theme.noticeColor(.announcement) == Theme.accent)
    }
}
