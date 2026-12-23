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

    @Test(arguments: looks) func theReadAloudMarkReadsOnItsRowInEveryAccent(theme: SupporterTheme, style: UIUserInterfaceStyle) {
        let traits = UITraitCollection {
            $0.userInterfaceStyle = style
            $0[SupporterThemeTrait.self] = theme
        }
        let page = ChatStyle.Ink(Theme.background, traits: traits)
        for accent in SupporterAccent.allCases.map(\.color) {
            let mark = ChatStyle.Ink(Theme.accentOnRow(accent), traits: traits)
            for wash in [0.16, 0.24] {
                #expect(mark.contrast(with: page.mixed(with: ChatStyle.Ink(accent, traits: traits), amount: wash)) >= 4.49)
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
