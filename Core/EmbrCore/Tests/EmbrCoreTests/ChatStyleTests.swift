import Foundation
import Testing
@testable import EmbrCore

@Suite("Chat styles")
struct ChatStyleTests {
    @Test("Every template's text reads on every part of its page")
    func templateTextContrast() throws {
        for template in ChatStyle.templates {
            let style = template.style
            let page = try #require(style.page, "\(template.id) has no page")
            let text = try #require(style.readableText)
            for stop in [page, style.pageEnd ?? page, try #require(style.middle)] {
                #expect(text.contrast(with: stop) >= 4.0, "\(template.id) text \(text.contrast(with: stop))")
            }
            if let bubble = style.bubbleInk {
                #expect(text.contrast(with: bubble) >= 4.0, "\(template.id) text on its bubble")
            }
        }
    }

    @Test("Every name in every palette reads on every template's page and bubble")
    func namesReadEverywhere() throws {
        for template in ChatStyle.templates {
            for palette in NamePalette.allCases {
                var style = template.style
                style.names = palette
                let middle = try #require(style.middle)
                for author in (0..<40).map({ "user-\($0)" }) {
                    let ink = try #require(style.nameInk(for: author, twitch: ChatColor(red: 30, green: 30, blue: 200)))
                    #expect(ink.contrast(with: middle) >= ChatStyle.nameContrast - 0.01, "\(template.id) \(palette.rawValue)")
                    if let bubble = style.bubbleInk {
                        #expect(ink.contrast(with: bubble) >= ChatStyle.nameContrast - 0.01, "\(template.id) \(palette.rawValue) on a bubble")
                    }
                }
            }
        }
    }

    @Test("A color that already reads keeps itself, and one that does not keeps its hue")
    func readableKeepsHue() {
        let hotPink = ChatStyle.Ink(0xFF4FA3)
        let dark = ChatStyle.Ink(0x111111)
        #expect(hotPink.readable(on: dark) == hotPink)
        let pale = ChatStyle.Ink(0xFFD3E2)
        let fixed = ChatStyle.Ink(0xFFB3D0).readable(on: pale)
        #expect(fixed.contrast(with: pale) >= ChatStyle.nameContrast)
        #expect(fixed.red > fixed.green, "still pink")
    }

    @Test("A chatter keeps the same palette color in every launch")
    func stablePaletteColors() {
        #expect(ChatStyle.stableIndex("lumenfox", count: 5) == ChatStyle.stableIndex("lumenfox", count: 5))
        #expect(ChatStyle.stableIndex("", count: 4) == ChatStyle.stableIndex("", count: 4))
        #expect(ChatStyle.stableIndex("anyone", count: 0) == 0)
        let spread = Set((0..<200).map { ChatStyle.stableIndex("viewer\($0)", count: 5) })
        #expect(spread.count == 5)
        #expect(ChatStyle.stableIndex("lumenfox", count: 5) == UInt64(0xcbf29ce484222325).fnvCheck("lumenfox", count: 5))
    }

    @Test("Text size and spacing are free; every other part is a look")
    func freeParts() {
        var style = ChatStyle.plain
        style.textScale = 1.3
        style.density = .roomy
        #expect(!style.hasLooks)
        #expect(style.freeParts == style)
        for template in ChatStyle.templates {
            let worn = style.wearing(template)
            #expect(worn.hasLooks, "\(template.id)")
            #expect(worn.textScale == 1.3 && worn.density == .roomy)
            #expect(worn.freeParts == style)
            #expect(worn.template == template.id)
        }
        var typeface = ChatStyle.plain
        typeface.typeface = .serif
        #expect(typeface.hasLooks)
        var named = ChatStyle.plain
        named.template = "paper"
        #expect(!named.hasLooks)
    }

    @Test("A style survives a round trip, and an older or newer one still opens")
    func coding() throws {
        let style = ChatStyle.templates[0].style
        let data = try JSONEncoder().encode(["1": style])
        let back = try JSONDecoder().decode([String: ChatStyle].self, from: data)
        #expect(back["1"] == style)
        let partial = Data(#"{"page":{"rgb":0},"textScale":1.12,"pattern":"glitter","density":"spacious"}"#.utf8)
        let read = try JSONDecoder().decode(ChatStyle.self, from: partial)
        #expect(read.page == ChatStyle.Ink(0))
        #expect(read.textScale == 1.15)
        #expect(read.pattern == .none)
        #expect(read.density == .standard)
        #expect(read.names == .twitch)
    }

    @Test("A background from another style brings its page, text and pattern ink and nothing else")
    func backdropSwap() throws {
        let sweet = try #require(ChatStyle.template(id: "strawberry-milk")).style
        let bold = try #require(ChatStyle.template(id: "neon-grid")).style
        let mixed = sweet.withBackdrop(of: bold)
        #expect(mixed.page == bold.page && mixed.pageEnd == bold.pageEnd && mixed.text == bold.text)
        #expect(mixed.patternInk == bold.patternInk)
        #expect(mixed.pattern == sweet.pattern && mixed.names == sweet.names && mixed.typeface == sweet.typeface)
        #expect(mixed.template == nil)
        #expect(mixed.isDark == true)
        let plainPage = sweet.withBackdrop(of: .plain)
        #expect(plainPage.page == nil && plainPage.isDark == nil && plainPage.bubbleInk == nil)
        #expect(plainPage.patternInk == sweet.patternInk)
    }

    @Test("The shelves hold both soft and loud looks, each id once")
    func shelves() {
        let ids = ChatStyle.templates.map(\.id)
        #expect(Set(ids).count == ids.count)
        for collection in ChatStyle.Template.Collection.allCases {
            #expect(ChatStyle.templates.filter { $0.collection == collection }.count >= 3)
        }
        #expect(ChatStyle.templates.contains { $0.collection == .sweet && $0.style.isDark == false })
        #expect(ChatStyle.templates.contains { $0.collection == .sweet && $0.style.isDark == true })
        #expect(ChatStyle.templates.filter { $0.collection == .bold }.allSatisfy { $0.style.isDark == true })
    }
}

private extension UInt64 {
    /// FNV-1a written out again from its definition, to pin `stableIndex` to it.
    func fnvCheck(_ text: String, count: Int) -> Int {
        var hash = self
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return Int(hash % UInt64(count))
    }
}
