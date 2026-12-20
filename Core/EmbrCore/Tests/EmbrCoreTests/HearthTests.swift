import Foundation
import Testing
@testable import EmbrCore

@Suite("Hearth")
struct HearthTests {
    private static let phone = SIMD2<Double>(375, 300)
    private static let pad = SIMD2<Double>(1194, 380)

    private static func members(live: Int, resting: Int, seed: UInt64 = 7) -> [HearthMember] {
        var random = HearthRandom(seed: seed)
        let liveMembers = (0..<live).map { HearthMember(id: "live\($0)", viewers: Int(pow(10, random.range(0.5, 5.2)))) }
        let restingMembers = (0..<resting).map { HearthMember(id: "rest\($0)", viewers: nil) }
        return liveMembers + restingMembers
    }

    private static func overlaps(_ bodies: [HearthBody], slack: Double = 0.5) -> [(String, String)] {
        var found: [(String, String)] = []
        for first in bodies.indices {
            for second in bodies.indices where second > first {
                let distance = ((bodies[first].position - bodies[second].position) * (bodies[first].position - bodies[second].position)).sum().squareRoot()
                if distance + slack < bodies[first].radius + bodies[second].radius {
                    found.append((bodies[first].id, bodies[second].id))
                }
            }
        }
        return found
    }

    private static func distance(_ lhs: SIMD2<Double>, _ rhs: SIMD2<Double>) -> Double {
        ((lhs - rhs) * (lhs - rhs)).sum().squareRoot()
    }

    private static func speed(_ body: HearthBody) -> Double {
        (body.velocity * body.velocity).sum().squareRoot()
    }

    private static func inside(_ body: HearthBody, _ size: SIMD2<Double>) -> Bool {
        body.position.x - body.radius >= 0 && body.position.x + body.radius <= size.x
            && body.position.y - body.radius >= 0 && body.position.y + body.radius <= size.y
    }

    @Test("Heat climbs with the audience and stays between a twentieth and one")
    func heat() {
        #expect(HearthHeat.of(viewers: 0) == 0.05)
        #expect(abs(HearthHeat.of(viewers: 90) - 0.25) < 0.001)
        #expect(abs(HearthHeat.of(viewers: 990) - 0.5) < 0.001)
        #expect(HearthHeat.of(viewers: 5_000_000) == 1)
        #expect(HearthHeat.of(viewers: 10) < HearthHeat.of(viewers: 11))
    }

    @Test("Rows lay out from the middle outwards")
    func centerOut() {
        #expect(HearthArrangement.centerOut([0, 1, 2, 3, 4]) == [4, 2, 0, 1, 3])
        #expect(HearthArrangement.centerOut([0]) == [0])
        #expect(HearthArrangement.centerOut([Int]()).isEmpty)
    }

    @Test("No two places overlap and every place is inside the hearth, for every mix up to 24 live and 120 resting", arguments: [phone, pad, SIMD2<Double>(320, 250), SIMD2<Double>(744, 330)])
    func placesNeverOverlap(size: SIMD2<Double>) {
        for live in [0, 1, 2, 3, 5, 8, 13, 24] {
            for resting in [0, 1, 4, 9, 17, 30, 60, 120] {
                var field = HearthField(size: size)
                field.show(Self.members(live: live, resting: resting))
                field.settle()
                #expect(Self.overlaps(field.bodies).isEmpty, "\(live) live, \(resting) resting in \(size)")
                for body in field.bodies {
                    #expect(Self.inside(body, size), "\(body.id) outside \(size) with \(live) live, \(resting) resting")
                }
                #expect(field.bodies.count + field.overflow == live + resting)
            }
        }
    }

    @Test("The live channels burn above the coals, and the hottest sits highest in the middle")
    func liveAboveCoals() {
        var field = HearthField(size: Self.phone)
        field.show([
            HearthMember(id: "small", viewers: 40),
            HearthMember(id: "huge", viewers: 80_000),
            HearthMember(id: "mid", viewers: 2_000),
            HearthMember(id: "a", viewers: nil),
            HearthMember(id: "b", viewers: nil),
            HearthMember(id: "c", viewers: nil),
        ])
        field.settle()
        let live = field.bodies.filter(\.isLive)
        let coals = field.bodies.filter { !$0.isLive }
        let lowestFlame = live.map { $0.position.y + $0.radius }.max() ?? 0
        let highestCoal = coals.map { $0.position.y - $0.radius }.min() ?? .infinity
        #expect(lowestFlame < highestCoal)
        let huge = field.bodies.first { $0.id == "huge" }!
        #expect(huge.radius == live.map(\.radius).max())
        #expect(abs(huge.position.x - Self.phone.x / 2) < huge.radius)
    }

    @Test("Coals shrink to fit the floor, and only those that do not fit at the smallest size are left out")
    func coalOverflow() {
        let width = Self.phone.x - 2 * HearthArrangement.sidePadding
        let few = HearthArrangement.coalSize(count: 6, width: width)
        let many = HearthArrangement.coalSize(count: 30, width: width)
        #expect(few.radius == HearthArrangement.largestCoal)
        #expect(many.radius < few.radius)
        #expect(many.radius >= HearthArrangement.smallestCoal)
        #expect(many.capacity == 30)
        let flood = HearthArrangement.coalSize(count: 500, width: width)
        #expect(flood.radius == HearthArrangement.smallestCoal)
        #expect(flood.capacity < 500)
        #expect(flood.capacity == HearthArrangement.moundCapacity(radius: HearthArrangement.smallestCoal, width: width))
    }

    @Test("Arrivals come to rest: the live channels at their places, the coals on the floor, none overlapping", arguments: [5, 14, 60])
    func arrivalSettles(resting: Int) {
        var field = HearthField(size: Self.pad)
        field.drifts = false
        field.show(Self.members(live: 5, resting: resting))
        #expect(field.isBusy)
        field.advance(by: 0)
        for _ in 0..<(8 * 60) { field.advance(by: 1.0 / 60) }
        #expect(!field.isBusy)
        #expect(Self.overlaps(field.bodies, slack: 1.5).isEmpty)
        for body in field.bodies {
            #expect(body.presence == 1)
            #expect(Self.speed(body) < 2, "\(body.id) still moves at \(Self.speed(body))")
            #expect(Self.inside(body, Self.pad), "\(body.id) outside")
            if body.isLive {
                #expect(Self.distance(body.position, body.target) < 1.5, "\(body.id) did not reach its place")
            } else {
                #expect(body.position.y > field.bedTop - 4 * body.radius, "\(body.id) floats above the bed")
            }
        }
    }

    @Test("A few coals lie scattered across the whole floor rather than packed in the middle")
    func coalsScatter() {
        var field = HearthField(size: Self.phone)
        field.show(Self.members(live: 0, resting: 4))
        field.settle()
        let xs = field.bodies.map(\.position.x)
        #expect((xs.max()! - xs.min()!) > Self.phone.x * 0.55)
        #expect(Self.overlaps(field.bodies).isEmpty)
    }

    @Test("A coal picked up and thrown flies, bounces off the walls and comes to rest on the floor")
    func throwing() {
        var field = HearthField(size: Self.phone)
        field.headroom = 100
        field.show(Self.members(live: 2, resting: 6))
        field.settle()
        let coal = field.bodies.first { !$0.isLive }!
        let grabbed = field.grab(coal.id, at: coal.position)
        #expect(grabbed)
        #expect(field.heldID == coal.id)
        var point = coal.position
        for _ in 0..<12 {
            point += SIMD2(-14, -18)
            field.drag(to: point, velocity: SIMD2(-1_680, -2_160))
            field.advance(by: 1.0 / 60)
        }
        let held = field.bodies.first { $0.id == coal.id }!
        #expect(Self.distance(held.position, point) < 12)
        field.release(throwing: SIMD2(-1_680, -2_160))
        #expect(field.heldID == nil)
        var highest = Double.infinity
        var bounced = false
        for _ in 0..<(8 * 60) {
            field.advance(by: 1.0 / 60)
            let flying = field.bodies.first { $0.id == coal.id }!
            highest = min(highest, flying.position.y)
            if flying.velocity.x > 0 { bounced = true }
            #expect(flying.position.y - flying.radius >= -field.headroom - 0.5)
        }
        let landed = field.bodies.first { $0.id == coal.id }!
        #expect(highest < 0, "it never flew above the field")
        #expect(bounced, "it never came back off the left wall")
        #expect(Self.speed(landed) < 2)
        #expect(Self.inside(landed, Self.phone))
        #expect(landed.angle != 0, "it did not roll")
        #expect(Self.overlaps(field.bodies, slack: 1.5).isEmpty)
    }

    @Test("A poked favorite hops, and a coal lands back on the floor")
    func poking() {
        var field = HearthField(size: Self.phone)
        field.show(Self.members(live: 1, resting: 3))
        field.settle()
        let coal = field.bodies.first { !$0.isLive }!
        field.poke(coal.id)
        for _ in 0..<12 { field.advance(by: 1.0 / 60) }
        #expect(field.bodies.first { $0.id == coal.id }!.position.y < coal.position.y - coal.radius)
        for _ in 0..<(5 * 60) { field.advance(by: 1.0 / 60) }
        let landed = field.bodies.first { $0.id == coal.id }!
        #expect(Self.speed(landed) < 2)
        #expect(abs(landed.position.y - coal.position.y) < 3)
    }

    @Test("Coals thrown onto a crowded floor pile up and come to rest without trembling")
    func pileRests() {
        var field = HearthField(size: Self.phone)
        field.drifts = false
        field.show(Self.members(live: 3, resting: 40))
        field.settle()
        for (index, coal) in field.bodies.filter({ !$0.isLive }).prefix(8).enumerated() {
            field.grab(coal.id, at: coal.position)
            field.drag(to: SIMD2(60 + Double(index) * 30, 40), velocity: .zero)
            for _ in 0..<20 { field.advance(by: 1.0 / 60) }
            field.release(throwing: SIMD2(Double(index % 2 == 0 ? 900 : -900), 300))
        }
        for _ in 0..<(10 * 60) { field.advance(by: 1.0 / 60) }
        #expect(!field.isBusy)
        #expect(Self.overlaps(field.bodies, slack: 1.5).isEmpty)
        let fastest = field.bodies.map(Self.speed).max() ?? 0
        #expect(fastest < 2, "the pile still trembles at \(fastest) pt/s")
        for body in field.bodies { #expect(Self.inside(body, Self.phone), "\(body.id) outside") }
    }

    @Test("A coal that goes live catches fire and rises into the flames")
    func ignition() {
        var field = HearthField(size: Self.phone)
        field.show([HearthMember(id: "x", viewers: nil), HearthMember(id: "y", viewers: nil), HearthMember(id: "z", viewers: 300)])
        field.settle()
        let before = field.bodies.first { $0.id == "x" }!
        let caught = field.show([HearthMember(id: "x", viewers: 5_000), HearthMember(id: "y", viewers: nil), HearthMember(id: "z", viewers: 300)])
        #expect(caught == ["x"])
        let lit = field.bodies.first { $0.id == "x" }!
        #expect(lit.ignitionAge == 0)
        #expect(lit.isLive)
        #expect(field.isBusy)
        #expect(!field.sparks.isEmpty)
        for _ in 0..<240 { field.advance(by: 1.0 / 60) }
        let risen = field.bodies.first { $0.id == "x" }!
        #expect(risen.position.y < before.position.y - risen.radius)
        #expect(risen.heat > 0.6)
        let again = field.show([HearthMember(id: "x", viewers: 5_000), HearthMember(id: "y", viewers: nil), HearthMember(id: "z", viewers: 300)])
        #expect(again.isEmpty)
    }

    @Test("The first fill and a newly starred live channel do not count as catching fire")
    func noFalseIgnition() {
        var field = HearthField(size: Self.phone)
        #expect(field.show(Self.members(live: 3, resting: 3)).isEmpty)
        #expect(field.show(Self.members(live: 3, resting: 3) + [HearthMember(id: "new", viewers: 100)]).isEmpty)
    }

    @Test("A removed favorite fades out and leaves the hearth")
    func removal() {
        var field = HearthField(size: Self.phone)
        field.show(Self.members(live: 2, resting: 2))
        field.settle()
        field.show(Array(Self.members(live: 2, resting: 2).dropFirst()))
        #expect(field.bodies.count == 4)
        #expect(field.body(at: field.bodies.first { $0.id == "live0" }!.position)?.id != "live0")
        for _ in 0..<60 { field.advance(by: 1.0 / 60) }
        #expect(field.bodies.count == 3)
        #expect(!field.bodies.contains { $0.id == "live0" })
    }

    @Test("A touch finds the favorite under the finger, the live one first, and nothing in empty air")
    func hitTest() {
        var field = HearthField(size: Self.phone)
        field.show(Self.members(live: 3, resting: 6))
        field.settle()
        for body in field.bodies {
            #expect(field.body(at: body.position)?.id == body.id)
        }
        #expect(field.body(at: SIMD2(2, 2)) == nil)
    }

    @Test("The same favorites and the same steps give the same fire")
    func deterministic() {
        func run() -> [SIMD2<Double>] {
            var field = HearthField(size: Self.phone)
            field.show(Self.members(live: 4, resting: 9))
            field.touch(at: SIMD2(180, 200), velocity: SIMD2(400, -50))
            for _ in 0..<90 { field.advance(by: 1.0 / 60) }
            field.touch(at: nil)
            for _ in 0..<90 { field.advance(by: 1.0 / 60) }
            return field.bodies.map(\.position) + field.sparks.map(\.position)
        }
        #expect(run() == run())
    }

    @Test("Sparks never pass their budget, and none rise when they are switched off")
    func sparkBudget() {
        var field = HearthField(size: Self.pad)
        field.sparkBudget = 40
        field.show(Self.members(live: 24, resting: 60))
        for frame in 0..<600 {
            field.touch(at: SIMD2(Double(frame % 300) * 3, 200), velocity: SIMD2(2_000, 0))
            field.advance(by: 1.0 / 60)
            #expect(field.sparks.count <= 40)
        }
        var still = HearthField(size: Self.phone)
        still.sparksRise = false
        still.show(Self.members(live: 3, resting: 3))
        for _ in 0..<120 { still.advance(by: 1.0 / 60) }
        #expect(still.sparks.isEmpty)
    }

    @Test("A coal asleep on top of the pile falls once what it rested on is pulled away")
    func supportTaken() {
        var field = HearthField(size: Self.phone)
        field.drifts = false
        field.show(Self.members(live: 0, resting: 12))
        field.advance(by: 0)
        for _ in 0..<(4 * 60) { field.advance(by: 1.0 / 60) }
        let floorY = field.floor
        guard let top = field.bodies.min(by: { $0.position.y < $1.position.y }), top.position.y < floorY - top.radius * 2 else {
            Issue.record("no coal rests on another")
            return
        }
        let under = field.bodies.filter { $0.id != top.id && $0.position.y > top.position.y && Self.distance($0.position, top.position) < $0.radius + top.radius + 2 }
        #expect(!under.isEmpty)
        for support in under {
            field.touch(at: support.position + SIMD2(0, support.radius * 0.6), velocity: .zero)
            for _ in 0..<30 { field.advance(by: 1.0 / 60) }
        }
        field.touch(at: nil)
        for _ in 0..<(5 * 60) { field.advance(by: 1.0 / 60) }
        #expect(Self.overlaps(field.bodies, slack: 1.5).isEmpty)
        for body in field.bodies where body.position.y < floorY - body.radius - 1 {
            let resting = field.bodies.contains { $0.id != body.id && $0.position.y > body.position.y + body.radius * 0.2 && Self.distance($0.position, body.position) < $0.radius + body.radius + 2 }
            #expect(resting, "\(body.id) sleeps in the air")
        }
    }

    @Test("A finger pushes the coals aside, and they come to rest on the floor once it lifts")
    func stirring() {
        var field = HearthField(size: Self.phone)
        field.drifts = false
        field.show(Self.members(live: 0, resting: 8))
        field.settle()
        let coal = field.bodies[0]
        field.touch(at: coal.position + SIMD2(coal.radius * 0.5, 0), velocity: .zero)
        for _ in 0..<20 { field.advance(by: 1.0 / 60) }
        let pushed = field.bodies.first { $0.id == coal.id }!
        #expect(Self.distance(pushed.position, coal.position) > 4)
        field.touch(at: nil)
        for _ in 0..<(6 * 60) { field.advance(by: 1.0 / 60) }
        #expect(!field.isBusy)
        #expect(Self.overlaps(field.bodies, slack: 1.5).isEmpty)
        for body in field.bodies {
            #expect(Self.speed(body) < 2)
            #expect(Self.inside(body, Self.phone))
        }
    }

    @Test("A resized hearth keeps every favorite and arranges them for the new size")
    func resize() {
        var field = HearthField(size: Self.phone)
        field.show(Self.members(live: 4, resting: 10))
        field.settle()
        field.resize(to: Self.pad)
        field.settle()
        #expect(field.bodies.count == 14)
        #expect(Self.overlaps(field.bodies).isEmpty)
        for body in field.bodies { #expect(Self.inside(body, Self.pad)) }
    }

    @Test("A long frame moves the fire on by at most a twelfth of a second")
    func longFrame() {
        var field = HearthField(size: Self.phone)
        field.show(Self.members(live: 2, resting: 2))
        field.advance(by: 5)
        #expect(field.time <= 1.0 / 12 + 1e-9)
    }
}
