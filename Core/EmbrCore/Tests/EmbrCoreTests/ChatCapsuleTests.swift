import Foundation
import Testing
@testable import EmbrCore

@Suite("Chat capsules")
struct ChatCapsuleTests {
    private static let violet = ChatStyle.Ink(0x9146FF)
    private static let pages: [(page: ChatStyle.Ink, text: ChatStyle.Ink)] = [
        (ChatStyle.Ink(0x121212), .white), (.white, .black),
    ] + ChatStyle.templates.compactMap { template in
        template.style.middle.flatMap { page in template.style.readableText.map { (page, $0) } }
    }

    @Test("A chat's name reads on its capsule on every page, at rest and in front, whatever plays behind it")
    func namesRead() {
        var worst = Double.infinity
        for (page, text) in Self.pages {
            for template in ChatStyle.templates {
                for palette in NamePalette.allCases {
                    var style = template.style
                    style.capsule.colors = palette
                    let paint = style.capsulePaint(page: page, text: text, fallback: Self.violet)
                    #expect(paint.text.contrast(with: paint.fill) >= 4.45, "\(template.id) at rest")
                    for color in paint.colors {
                        let washed = paint.fill.mixed(with: color, amount: ChatStyle.capsuleWash)
                        worst = min(worst, paint.text.contrast(with: washed))
                    }
                    for color in [paint.selectedFill] + paint.selectedColors {
                        #expect(paint.selectedText.contrast(with: color) >= 4.45, "\(template.id) \(palette.rawValue) in front")
                    }
                    #expect(paint.colors.count == 3 && paint.selectedColors.count == 3)
                }
            }
        }
        #expect(worst >= 3, "worst name over an effect: \(worst)")
    }

    @Test("A capsule at rest stands out from the page it lies on, a white one too")
    func capsuleIsSeen() {
        for page in ChatStyle.templates.compactMap(\.style.middle) + [.white, .black] {
            let fill = ChatStyle.capsuleFill(page: page, text: page.luminance < 0.4 ? .white : .black)
            #expect(abs(fill.luminance - page.luminance) > 0.004, "\(page)")
            #expect(fill != page)
        }
    }

    @Test("A template saved before capsules had effects takes its own, and a style made by hand stays plain")
    func olderStyles() throws {
        let saved = Data(#"{"template":"inferno","page":{"rgb":1443332},"pattern":"flames"}"#.utf8)
        #expect(try JSONDecoder().decode(ChatStyle.self, from: saved).capsule.effect == .embers)
        let custom = Data(#"{"page":{"rgb":0}}"#.utf8)
        #expect(try JSONDecoder().decode(ChatStyle.self, from: custom).capsule == .plain)
        let newer = Data(#"{"capsule":{"effect":"wormhole","strength":"wild","colors":"mauve"}}"#.utf8)
        let read = try JSONDecoder().decode(ChatStyle.self, from: newer)
        #expect(read.capsule == ChatCapsule(.none, strength: .wild))
    }

    @Test("A capsule's effect is a look, and changing a page leaves it alone")
    func isALook() throws {
        var style = ChatStyle.plain
        style.capsule = ChatCapsule(.comets)
        #expect(style.hasLooks)
        #expect(style.freeParts.capsule == .plain)
        let forest = try #require(ChatStyle.template(id: "forest")).style
        #expect(style.withBackdrop(of: forest).capsule == style.capsule)
        let back = try JSONDecoder().decode(ChatStyle.self, from: JSONEncoder().encode(style))
        #expect(back == style)
    }

    @Test("A liquid capsule fills with what arrived and never runs over")
    func fill() {
        let levels = [0, 1, 5, 20, 100, 5000].map(ChatCapsule.fill(unread:))
        #expect(levels == levels.sorted())
        #expect(levels.first == 0.24)
        #expect(levels.allSatisfy { $0 <= 0.901 })
        #expect(ChatCapsule.fill(unread: -3) == 0.24)
    }

    @Test("Every effect keeps the number the shader knows it by")
    func shaderNumbers() {
        #expect(ChatCapsule.Effect.allCases.map(\.rawValue) == [
            "none", "neon", "comets", "shimmer", "aurora", "hologram", "embers", "liquid", "hearts", "stars", "petals", "bolts",
        ])
    }
}
