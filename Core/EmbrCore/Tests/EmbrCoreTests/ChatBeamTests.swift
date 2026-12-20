import Foundation
import Testing
@testable import EmbrCore

@Suite("Chat beam")
struct ChatBeamTests {
    @Test("Every preset has its own id, stays inside the ranges and survives a round trip")
    func templates() throws {
        let ids = ChatBeam.templates.compactMap(\.template)
        #expect(ids.count == ChatBeam.templates.count)
        #expect(Set(ids).count == ids.count)
        #expect(ChatBeam.templates.first == .standard)
        #expect(Set(ChatBeam.templates.map(\.form)) == Set(ChatBeam.Form.allCases), "every form has a preset")
        for beam in ChatBeam.templates {
            #expect(ChatBeam.brightnessRange.contains(beam.brightness))
            #expect(ChatBeam.speedRange.contains(beam.speed))
            #expect(ChatBeam.heightRange.contains(beam.height))
            #expect(beam.colors.count <= ChatBeam.maximumColors)
            let data = try JSONEncoder().encode(beam)
            #expect(try JSONDecoder().decode(ChatBeam.self, from: data) == beam)
            #expect(ChatBeam.template(id: beam.template!) == beam)
        }
    }

    @Test("Every shelf holds several presets, and together they are every preset once")
    func shelves() {
        #expect(ChatBeam.shelves.map(\.shelf) == ChatBeam.Shelf.allCases)
        for (shelf, beams) in ChatBeam.shelves {
            #expect(beams.count >= 5, "\(shelf) is thin")
            #expect(beams.allSatisfy { $0.colors.isEmpty || $0.colors.count == 3 })
        }
        #expect(ChatBeam.templates.count == ChatBeam.shelves.reduce(0) { $0 + $1.beams.count })
        #expect(ChatBeam.templates.count >= 36)
    }

    @Test("Each form keeps the shader index it shipped with, so a saved beam draws the same after an update")
    func shaderIndexes() {
        let shipped: [ChatBeam.Form] = [.ember, .aurora, .plasma, .tide, .prism, .comet, .hearts, .glitter, .petals, .bubbles, .equalizer, .pixels, .horizon, .codeRain, .heartbeat, .lava]
        #expect(ChatBeam.Form.allCases == shipped)
        for (index, form) in shipped.enumerated() {
            #expect(form.shaderIndex == Float(index))
        }
    }

    @Test("Settings outside the ranges are pulled in, and a fourth color is dropped")
    func clamping() {
        let beam = ChatBeam(form: .plasma, colors: [.white, .black, .white, .black], brightness: 9, speed: -1, height: 0)
        #expect(beam.brightness == ChatBeam.brightnessRange.upperBound)
        #expect(beam.speed == ChatBeam.speedRange.lowerBound)
        #expect(beam.height == ChatBeam.heightRange.lowerBound)
        #expect(beam.colors.count == 3)
    }

    @Test("A stored beam from a later version, or a damaged one, still opens")
    func decodingFallbacks() throws {
        let future = Data(#"{"form":"vortex","colors":[{"rgb":16711680}],"brightness":5}"#.utf8)
        let beam = try JSONDecoder().decode(ChatBeam.self, from: future)
        #expect(beam.form == .ember)
        #expect(beam.colors == [ChatStyle.Ink(0xFF0000)])
        #expect(beam.brightness == ChatBeam.brightnessRange.upperBound)
        #expect(beam.speed == 1)
        #expect(beam.reacts)
    }

    @Test("A change by hand leaves the preset, and only the standard beam is standard")
    func changes() {
        let campfire = ChatBeam.template(id: "campfire")!
        let brighter = campfire.changed { $0.brightness = 1.4 }
        #expect(brighter.template == nil)
        #expect(brighter.brightness == 1.4)
        #expect(ChatBeam.standard.isStandard)
        #expect(!campfire.isStandard)
        #expect(ChatBeam.standard.changed { _ in }.isStandard, "a change that changes nothing is still the standard beam")
        #expect(!ChatBeam.standard.changed { $0.reacts = false }.isStandard)
    }

    @Test("The shader always gets three colors, the accent's shades when the beam follows it")
    func shaderColors() {
        let accent = ChatStyle.Ink(0x9146FF)
        let follows = ChatBeam.standard.shaderColors(accent: accent)
        #expect(follows.count == 3)
        #expect(follows[1] == accent)
        #expect(follows[0].luminance > accent.luminance)
        #expect(follows[2].luminance < accent.luminance)
        let two = ChatBeam(form: .tide, colors: [.white, .black]).shaderColors(accent: accent)
        #expect(two == [.white, .black, .white])
        #expect(ChatBeam(form: .tide, colors: [.black]).shaderColors(accent: accent).count == 3)
    }

    @Test("Messages lift the beam and send sparks, which settle and fade on their own")
    func energy() {
        var energy = ChatBeamEnergy(seed: 7)
        #expect(energy.level(at: 0) == 0)
        energy.note(messages: 1, at: 1)
        let lifted = energy.level(at: 1)
        #expect(abs(lifted - ChatBeamEnergy.liftPerMessage) < 1e-9)
        #expect(abs(energy.level(at: 1 + ChatBeamEnergy.halfLife) - lifted / 2) < 1e-9)
        #expect(energy.liveSparks(at: 1.5).count == 1)
        #expect(energy.liveSparks(at: 1 + ChatBeamEnergy.sparkLife).isEmpty)
        #expect(energy.liveSparks(at: 0.5).isEmpty, "a spark is not in the air before it was born")
        for spark in energy.sparks {
            #expect((0...1).contains(spark.position))
            #expect((0.55...1).contains(spark.strength))
        }
    }

    @Test("A flooding chat glows without pinning, and keeps no more sparks than the shader takes")
    func flood() {
        var energy = ChatBeamEnergy(seed: 3)
        var time = 0.0
        for _ in 0..<200 {
            energy.note(messages: 5, at: time)
            time += 0.2
        }
        let level = energy.level(at: time)
        #expect(level > 0.6)
        #expect(level <= 1)
        #expect(energy.sparks.count <= ChatBeamEnergy.sparkCapacity)
        #expect(energy.sparks.map(\.born) == energy.sparks.map(\.born).sorted(), "newest last")
    }

    @Test("A surge lifts the beam all the way and starts its sweep")
    func surge() {
        var energy = ChatBeamEnergy()
        #expect(energy.surgeAge(at: 4) == nil)
        energy.note(messages: 2, at: 1)
        energy.surge(at: 2)
        #expect(energy.level(at: 2) == 1)
        #expect(energy.surgeAge(at: 2.5) == 0.5)
    }

    @Test("The same seed puts the sparks in the same places")
    func deterministic() {
        var first = ChatBeamEnergy(seed: 42)
        var second = ChatBeamEnergy(seed: 42)
        first.note(messages: 4, at: 1)
        second.note(messages: 4, at: 1)
        #expect(first == second)
    }

    @Test("Mixing moves a color toward another")
    func mixing() {
        let gray = ChatStyle.Ink.black.mixed(with: .white, by: 0.5)
        #expect(abs(gray.red - 0.5) < 0.01)
        #expect(ChatStyle.Ink.black.mixed(with: .white, by: 2) == .white)
        #expect(ChatStyle.Ink.black.mixed(with: .white, by: -1) == .black)
    }
}
