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

    @Test("Moving from the arrival to rest never leaves two favorites overlapping once they have settled")
    func arrivalSettles() {
        var field = HearthField(size: Self.phone)
        field.drifts = false
        field.show(Self.members(live: 5, resting: 14))
        #expect(field.isBusy)
        field.advance(by: 0)
        for _ in 0..<(6 * 60) { field.advance(by: 1.0 / 60) }
        #expect(!field.isBusy)
        #expect(Self.overlaps(field.bodies, slack: 1).isEmpty)
        for body in field.bodies {
            #expect(body.presence == 1)
            #expect(((body.position - body.target) * (body.position - body.target)).sum().squareRoot() < 1.5, "\(body.id) did not reach its place")
        }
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

    @Test("A finger pushes the coals aside, and they settle back once it lifts")
    func stirring() {
        var field = HearthField(size: Self.phone)
        field.drifts = false
        field.show(Self.members(live: 0, resting: 8))
        field.settle()
        let coal = field.bodies[0]
        field.touch(at: coal.position + SIMD2(coal.radius * 0.5, 0), velocity: .zero)
        for _ in 0..<20 { field.advance(by: 1.0 / 60) }
        let pushed = field.bodies.first { $0.id == coal.id }!
        #expect(((pushed.position - coal.position) * (pushed.position - coal.position)).sum().squareRoot() > 4)
        field.touch(at: nil)
        for _ in 0..<300 { field.advance(by: 1.0 / 60) }
        let back = field.bodies.first { $0.id == coal.id }!
        #expect(((back.position - coal.position) * (back.position - coal.position)).sum().squareRoot() < 1.5)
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
