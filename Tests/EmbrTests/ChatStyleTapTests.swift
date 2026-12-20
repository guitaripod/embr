import EmbrCore
import Testing
import UIKit

@testable import Embr

@MainActor
struct ChatStyleTapTests {
    @Test func tappingATemplateCardWearsItsStyle() throws {
        let controls = ChatStyleControls()
        controls.buildAll()
        var chosen: [ChatStyle] = []
        controls.onChange = { chosen.append($0) }
        let cards = controls.descendants(of: ChatStyleCard.self)
        #expect(cards.count == ChatStyle.templates.count + 1)
        let strawberry = try #require(cards.first { $0.accessibilityLabel == ChatStyle.templates[0].title })
        strawberry.sendActions(for: .touchUpInside)
        #expect(chosen.last?.template == ChatStyle.templates[0].id)
        #expect(strawberry.isSelected)
        let plain = try #require(cards.first { $0.accessibilityLabel == String(localized: "Embr", comment: "Chat style name: the app's own look") })
        plain.sendActions(for: .touchUpInside)
        #expect(chosen.count == 2)
        #expect(chosen.last?.hasLooks == false)
    }

    @Test func tappingTheWornStylePillOpensTheStyleSheet() throws {
        let column = ChatColumnView(frame: .zero)
        var opened = 0
        column.onStyle = { opened += 1 }
        let pill = try #require(column.descendants(of: ChatStyleWornPill.self).first)
        pill.sendActions(for: .touchUpInside)
        #expect(opened == 1)
    }

    @Test func tappingTheLookTastePillKeepsTheLook() {
        let pill = LookTastePill()
        var kept = 0
        pill.onKeep = { kept += 1 }
        pill.sendActions(for: .touchUpInside)
        #expect(kept == 1)
    }
}
