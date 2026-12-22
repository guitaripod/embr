import Foundation
import Testing
@testable import EmbrCore

@Suite("Subtitle look")
struct SubtitleLookTests {
    @Test("Every preset has its own id and survives a round trip, and the first is everyone's")
    func templates() throws {
        let ids = SubtitleLook.templates.compactMap(\.template)
        #expect(ids.count == SubtitleLook.templates.count)
        #expect(Set(ids).count == ids.count)
        #expect(SubtitleLook.templates.first == .standard)
        #expect(SubtitleLook.templates.count { $0.isStandard } == 1)
        #expect(SubtitleLook.shelves.map(\.shelf) == SubtitleLook.Shelf.allCases)
        for look in SubtitleLook.templates {
            #expect(SubtitleLook.strengths.contains(look.strength))
            let data = try JSONEncoder().encode(look)
            #expect(try JSONDecoder().decode(SubtitleLook.self, from: data) == look)
            #expect(SubtitleLook.template(id: look.template!) == look)
        }
    }

    @Test("Every part of a look is on some preset")
    func variety() {
        #expect(Set(SubtitleLook.templates.map(\.backing)) == Set(SubtitleLook.Backing.allCases))
        #expect(Set(SubtitleLook.templates.map(\.edge)) == Set(SubtitleLook.Edge.allCases))
        #expect(Set(SubtitleLook.templates.map(\.typeface)) == Set(ChatStyle.Typeface.allCases))
        #expect(Set(SubtitleLook.templates.map(\.mark)) == Set(SubtitleLook.Mark.allCases))
        #expect(SubtitleLook.templates.contains { $0.followsWords && $0.said == nil })
        #expect(SubtitleLook.templates.contains { $0.followsWords && $0.said != nil })
    }

    @Test("A preset can be read: on its back in its own colors, or over any picture by an edge")
    func contrast() {
        for look in SubtitleLook.templates {
            guard look.backing != .none else {
                #expect(look.edge != .none, "\(look.template ?? "") has nothing between its words and the picture")
                #expect(look.text.contrast(with: look.edgeInk) >= 4.5, "\(look.template ?? "") blends into its own edge")
                continue
            }
            #expect(look.readableText == look.text, "\(look.template ?? "")")
            #expect(look.readableSaid == look.said, "\(look.template ?? "")")
        }
    }

    @Test("Colors picked by hand are moved until they can be read on the back, and left alone without one")
    func readable() {
        let faint = SubtitleLook.standard.changed { $0.text = SubtitleLook.Ink(0x202020) }
        #expect(faint.readableText.contrast(with: .black) >= SubtitleLook.contrast)
        #expect(faint.text == SubtitleLook.Ink(0x202020))
        #expect(faint.changed { $0.backing = .none }.readableText == SubtitleLook.Ink(0x202020))
    }

    @Test("A change by hand leaves the preset, and changing it back is everyone's look again")
    func changing() {
        let changed = SubtitleLook.standard.changed { $0.typeface = .serif }
        #expect(changed.template == nil && !changed.isStandard && !changed.hasStandardWords)
        #expect(changed.changed { $0.typeface = .standard } == .standard, "a look changed back is its preset again")
        #expect(changed.changed { _ in } == changed)
        let marked = SubtitleLook.standard.changed { $0.mark = .heart }
        #expect(!marked.isStandard && marked.hasStandardWords)
        #expect(SubtitleLook.standard.changed { $0.strength = 7 }.strength == 1)
    }

    @Test("A look from a later version, or a damaged one, still opens")
    func decodingFallbacks() throws {
        let future = Data(#"{"typeface":"gothic","backing":"cloud","text":{"rgb":255},"strength":-3,"mark":"rocket","glow":"red"}"#.utf8)
        let look = try JSONDecoder().decode(SubtitleLook.self, from: future)
        #expect(look.typeface == .standard && look.backing == .card && look.mark == .tick)
        #expect(look.text == SubtitleLook.Ink(0x0000FF))
        #expect(look.strength == SubtitleLook.strengths.lowerBound)
        #expect(look.glow == nil)
        #expect(try JSONDecoder().decode(SubtitleLook.self, from: Data("{}".utf8)).isStandard)
    }
}
