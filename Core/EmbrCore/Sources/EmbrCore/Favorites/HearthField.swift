import Foundation

/// One favorite in the hearth as it moves: where it is, how hot it burns and how far it has faded in or out.
public struct HearthBody: Sendable, Equatable {
    public let id: String
    /// A number in 0..<1 of the channel's own, which sets its flicker and drift apart from its neighbours'.
    public let seed: Double
    public internal(set) var isLive: Bool
    public internal(set) var heat: Double
    public internal(set) var position: SIMD2<Double>
    public internal(set) var radius: Double
    /// 0 while it fades in or after it has faded out, 1 in between.
    public internal(set) var presence: Double
    /// Seconds since it caught fire in front of the viewer, or infinity.
    public internal(set) var ignitionAge: Double
    /// 1 while a finger rests on it, easing back to 0.
    public internal(set) var press: Double
    /// How far it burns as a live channel rather than a coal, easing over a second when it catches or goes out.
    public internal(set) var glow: Double
    var targetHeat: Double
    var target: SIMD2<Double>
    var targetRadius: Double
    var velocity: SIMD2<Double>
    var isLeaving: Bool
    var isPressed: Bool

    public var isShown: Bool { presence > 0.01 }
}

/// A spark rising out of the fire.
public struct HearthSpark: Sendable, Equatable {
    public internal(set) var position: SIMD2<Double>
    public let size: Double
    public internal(set) var age: Double
    public let life: Double
    /// How hot the fire it left was, which sets how bright it starts.
    public let heat: Double
    var velocity: SIMD2<Double>
    let sway: Double

    /// How far through its life the spark is, from 0 to 1.
    public var fraction: Double { min(age / life, 1) }
}

/// The favorites as a fire, in points with y downwards: live channels burn in rows above the bed and rise into place
/// when they go live, the rest rest on the floor as coals, sparks rise from both, and a finger stirs it. Every
/// favorite springs towards its place in a ``HearthArrangement`` and is kept clear of its neighbours, so a change in
/// who is live is a movement and never a jump. Pure and seeded: the same favorites and the same steps give the same
/// fire, on any platform.
public struct HearthField: Sendable {
    public private(set) var size: SIMD2<Double>
    public private(set) var bodies: [HearthBody] = []
    public private(set) var sparks: [HearthSpark] = []
    public private(set) var time: Double = 0
    public private(set) var arrangement: HearthArrangement
    /// Whether the live channels wander about their places. Off under Reduce Motion.
    public var drifts = true
    /// Whether sparks rise at all. Off under Reduce Motion.
    public var sparksRise = true
    /// The most sparks in the air at once.
    public var sparkBudget = 150

    private var members: [HearthMember] = []
    private var random: HearthRandom
    private var sparkDebt: [String: Double] = [:]
    private var bedDebt = 0.0
    private var finger: Finger?
    private var lastStir = -Double.infinity
    private var leftover = 0.0

    private struct Finger: Sendable {
        var point: SIMD2<Double>
        var velocity: SIMD2<Double>
    }

    static let stepLength = 1.0 / 120
    static let mostStepsPerFrame = 10
    static let stiffness = 30.0
    static let damping = 7.6
    static let ignitionLength = 1.8
    static let fingerReach = 84.0

    public init(size: SIMD2<Double>, seed: UInt64 = 0x00E3_B5C1) {
        self.size = size
        random = HearthRandom(seed: seed)
        arrangement = HearthArrangement(size: size, live: [], resting: [])
    }

    /// The y of the floor the coals rest on, and the top of their mound.
    public var floor: Double { arrangement.floor }
    public var bedTop: Double { arrangement.bedTop }

    /// The live channels' share of the fire: 0 with none, nearing 1 with several big ones.
    public var blaze: Double {
        let total = bodies.reduce(0) { $0 + ($1.isLive ? $1.heat * $1.presence : 0) }
        return 1 - exp(-total * 0.9)
    }

    /// Whether something moves quickly enough to need the display's fastest rate: a finger, a channel catching fire,
    /// one fading in or out, or one still travelling to its place.
    public var isBusy: Bool {
        if finger != nil || time - lastStir < 0.6 { return true }
        return bodies.contains { body in
            body.ignitionAge < Self.ignitionLength
                || abs(body.glow - (body.isLive ? 1 : 0)) > 0.02
                || (body.isLeaving && body.presence > 0)
                || (!body.isLeaving && body.presence < 1)
                || simdLength(body.velocity) > 22
        }
    }

    /// Whether anything is live, which keeps the flames and the drift moving.
    public var hasLiveChannels: Bool { bodies.contains { $0.isLive && $0.isShown } }

    public var overflow: Int { arrangement.overflow }

    /// Puts the hearth's favorites in place: live ones with their audience, the rest as coals in the order given.
    /// Returns the channels that were coals here and are live now, which catch fire as they rise.
    @discardableResult
    public mutating func show(_ next: [HearthMember]) -> [String] {
        let firstFill = bodies.isEmpty
        members = next
        let liveMembers = next.filter(\.isLive).sorted { ($0.viewers ?? 0) > ($1.viewers ?? 0) }
        arrangement = Self.arrange(live: liveMembers, resting: next.filter { !$0.isLive }.map(\.id), size: size)
        var ignited: [String] = []
        var seen: Set<String> = []
        for member in next {
            guard let place = arrangement.places[member.id] else { continue }
            seen.insert(member.id)
            let heat = member.viewers.map(HearthHeat.of(viewers:)) ?? 0
            if let index = bodies.firstIndex(where: { $0.id == member.id }) {
                if member.isLive, !bodies[index].isLive, !bodies[index].isLeaving {
                    ignited.append(member.id)
                    bodies[index].ignitionAge = 0
                    bodies[index].velocity.y -= 220
                    burst(at: bodies[index].position, radius: bodies[index].radius, count: 34)
                }
                bodies[index].isLive = member.isLive
                bodies[index].targetHeat = heat
                bodies[index].target = place.center
                bodies[index].targetRadius = place.radius
                bodies[index].isLeaving = false
            } else {
                bodies.append(arrival(of: member, heat: heat, place: place, firstFill: firstFill))
            }
        }
        for index in bodies.indices where !seen.contains(bodies[index].id) {
            bodies[index].isLeaving = true
            bodies[index].isPressed = false
        }
        sparkDebt = sparkDebt.filter { seen.contains($0.key) }
        return ignited
    }

    /// A new favorite enters: a live one climbs out of the floor, a coal drops onto the mound.
    private mutating func arrival(of member: HearthMember, heat: Double, place: HearthArrangement.Place, firstFill: Bool) -> HearthBody {
        let seed = HearthRandom.seed(for: member.id)
        let start: SIMD2<Double>
        if member.isLive {
            let x = firstFill ? place.center.x : size.x / 2 + random.range(-20, 20)
            start = SIMD2(x, size.y + place.radius * 1.2)
        } else {
            start = SIMD2(place.center.x, place.center.y - random.range(24, 70))
        }
        return HearthBody(
            id: member.id,
            seed: seed,
            isLive: member.isLive,
            heat: member.isLive ? heat * 0.4 : 0,
            position: start,
            radius: place.radius * 0.6,
            presence: 0,
            ignitionAge: .infinity,
            press: 0,
            glow: member.isLive ? 1 : 0,
            targetHeat: heat,
            target: place.center,
            targetRadius: place.radius,
            velocity: SIMD2(0, member.isLive ? -120 : 0),
            isLeaving: false,
            isPressed: false
        )
    }

    /// The same favorites in a hearth of another size.
    public mutating func resize(to next: SIMD2<Double>) {
        guard next != size, next.x > 1, next.y > 1 else { return }
        let scale = next / size
        size = next
        for index in bodies.indices {
            bodies[index].position *= scale
        }
        show(members)
    }

    /// Makes `id` catch fire again where it is, as a channel that just went live does.
    public mutating func ignite(_ id: String) {
        guard let index = bodies.firstIndex(where: { $0.id == id }) else { return }
        bodies[index].ignitionAge = 0
        burst(at: bodies[index].position, radius: bodies[index].radius, count: 34)
    }

    /// Everything at its place at once with nothing in the air, for Reduce Motion and for pictures of the hearth.
    public mutating func settle() {
        bodies.removeAll(where: \.isLeaving)
        for index in bodies.indices {
            bodies[index].position = bodies[index].target
            bodies[index].radius = bodies[index].targetRadius
            bodies[index].heat = bodies[index].targetHeat
            bodies[index].presence = 1
            bodies[index].glow = bodies[index].isLive ? 1 : 0
            bodies[index].velocity = .zero
            bodies[index].ignitionAge = .infinity
        }
        sparks.removeAll()
    }


    /// The favorite under `point`, the live ones first, or nil.
    public func body(at point: SIMD2<Double>) -> HearthBody? {
        let hits = bodies.filter { body in
            guard body.presence > 0.5, !body.isLeaving else { return false }
            let reach = body.radius + (body.isLive ? 8 : 4)
            return simdLength(body.position - point) <= reach
        }
        return hits.min { lhs, rhs in
            if lhs.isLive != rhs.isLive { return lhs.isLive }
            return simdLength(lhs.position - point) / lhs.radius < simdLength(rhs.position - point) / rhs.radius
        }
    }

    /// A finger came down, moved or lifted; the coals and flames near it are pushed aside and drawn along, and sparks
    /// fly off it as it moves.
    public mutating func touch(at point: SIMD2<Double>?, velocity: SIMD2<Double> = .zero) {
        guard let point else {
            finger = nil
            return
        }
        finger = Finger(point: point, velocity: velocity)
        lastStir = time
    }

    /// Holds `id` as pressed (it swells a little and shows its name), or lets every favorite go with nil.
    public mutating func press(_ id: String?) {
        for index in bodies.indices {
            bodies[index].isPressed = bodies[index].id == id
        }
    }


    /// Moves the fire on by `seconds`, in fixed steps of 1/120 s so the result does not depend on the frame rate.
    public mutating func advance(by seconds: Double) {
        leftover += min(max(seconds, 0), Self.stepLength * Double(Self.mostStepsPerFrame))
        while leftover >= Self.stepLength {
            leftover -= Self.stepLength
            step(Self.stepLength)
        }
    }

    private mutating func step(_ dt: Double) {
        time += dt
        for index in bodies.indices {
            var body = bodies[index]
            move(&body, dt: dt)
            bodies[index] = body
        }
        separate()
        bodies.removeAll { $0.isLeaving && $0.presence <= 0 }
        if sparksRise { rise(dt) }
    }

    private func move(_ body: inout HearthBody, dt: Double) {
        body.radius += (body.targetRadius - body.radius) * min(dt * 7, 1)
        body.heat += (body.targetHeat - body.heat) * min(dt * 2.4, 1)
        body.presence = body.isLeaving ? max(body.presence - dt * 3.2, 0) : min(body.presence + dt * 2.4, 1)
        body.press += ((body.isPressed ? 1 : 0) - body.press) * min(dt * 16, 1)
        body.glow += ((body.isLive ? 1 : 0) - body.glow) * min(dt * 2.2, 1)
        if body.ignitionAge.isFinite {
            body.ignitionAge += dt
            if body.ignitionAge > Self.ignitionLength * 2 { body.ignitionAge = .infinity }
        }
        var anchor = body.target
        if drifts, body.isLive {
            let phase = body.seed * 40
            anchor += SIMD2(sin(time * 0.37 + phase), cos(time * 0.29 + phase * 1.3)) * body.radius * 0.09
        }
        var force = (anchor - body.position) * Self.stiffness - body.velocity * Self.damping
        if let finger {
            force += push(body, from: finger)
        }
        body.velocity += force * dt
        body.position += body.velocity * dt
        let low = body.radius + 2
        let left = body.radius + 4
        let right = size.x - body.radius - 4
        if body.position.x < left || body.position.x > right {
            body.position.x = min(max(body.position.x, left), max(right, left))
            body.velocity.x *= -0.3
        }
        if body.position.y < low {
            body.position.y = low
            body.velocity.y = max(body.velocity.y, 0)
        }
        let deepest = body.isLive || body.presence < 1 ? size.y + body.radius * 2 : floor - body.radius + 2
        if body.position.y > deepest {
            body.position.y = deepest
            body.velocity.y = min(body.velocity.y, 0)
        }
    }

    private func push(_ body: HearthBody, from finger: Finger) -> SIMD2<Double> {
        let offset = body.position - finger.point
        let distance = simdLength(offset)
        let reach = Self.fingerReach + body.radius
        guard distance < reach else { return .zero }
        let closeness = 1 - distance / reach
        let away = distance > 0.001 ? offset / distance : SIMD2(0, -1)
        let weight = body.isLive ? 1.0 : 0.55
        return (away * closeness * closeness * 2600 + finger.velocity * closeness * 2.6) * weight
    }

    /// Keeps every pair of favorites near their places apart, the smaller one giving way more. A favorite still
    /// travelling to its place passes over the others, so a crowd can never jam on the way.
    private mutating func separate() {
        guard bodies.count > 1 else { return }
        let settled = bodies.map { body in
            body.presence > 0.05 && !body.isLeaving && simdLengthSquared(body.position - body.target) < body.radius * body.radius
        }
        for first in 0..<(bodies.count - 1) where settled[first] {
            for second in (first + 1)..<bodies.count where settled[second] {
                let offset = bodies[second].position - bodies[first].position
                let reach = bodies[first].radius + bodies[second].radius + 2
                let squared = simdLengthSquared(offset)
                guard squared < reach * reach else { continue }
                let distance = squared.squareRoot()
                let normal = distance > 0.0001 ? offset / distance : SIMD2(1, 0)
                let overlap = reach - distance
                let firstWeight = 1 / (bodies[first].radius * bodies[first].radius)
                let secondWeight = 1 / (bodies[second].radius * bodies[second].radius)
                let total = firstWeight + secondWeight
                bodies[first].position -= normal * overlap * firstWeight / total
                bodies[second].position += normal * overlap * secondWeight / total
                let closing = simdDot(bodies[second].velocity - bodies[first].velocity, normal)
                if closing < 0 {
                    bodies[first].velocity += normal * closing * firstWeight / total
                    bodies[second].velocity -= normal * closing * secondWeight / total
                }
            }
        }
    }


    private mutating func rise(_ dt: Double) {
        for index in sparks.indices {
            var spark = sparks[index]
            spark.velocity.x += sin(time * 2.6 + spark.sway + spark.position.y * 0.034) * 30 * dt
            spark.velocity.y -= 9 * dt
            spark.velocity *= 1 - 0.32 * dt
            spark.position += spark.velocity * dt
            spark.age += dt
            sparks[index] = spark
        }
        sparks.removeAll { $0.age >= $0.life }
        for index in bodies.indices where bodies[index].isShown && !bodies[index].isLeaving {
            let body = bodies[index]
            let rate = body.isLive ? (1.4 + 8 * body.heat) * body.presence : 0
            guard rate > 0 else { continue }
            var debt = sparkDebt[body.id, default: random.unit()] + rate * dt
            while debt >= 1 {
                debt -= 1
                emit(from: body)
            }
            sparkDebt[body.id] = debt
        }
        let coals = bodies.filter { !$0.isLive && $0.isShown && !$0.isLeaving }
        if !coals.isEmpty {
            bedDebt += min(Double(coals.count) * 0.16, 2.6) * dt
            while bedDebt >= 1 {
                bedDebt -= 1
                let coal = coals[Int(random.unit() * Double(coals.count)) % coals.count]
                emit(from: coal)
            }
        }
        if let finger, simdLength(finger.velocity) > 60, sparks.count < sparkBudget, random.unit() < min(simdLength(finger.velocity) / 1600, 0.6) {
            add(HearthSpark(
                position: finger.point + SIMD2(random.range(-10, 10), random.range(-6, 6)),
                size: random.range(1.2, 2.6),
                age: 0,
                life: random.range(0.8, 1.6),
                heat: 0.8,
                velocity: finger.velocity * 0.25 + SIMD2(random.range(-30, 30), random.range(-90, -40)),
                sway: random.range(0, 6.28)
            ))
        }
    }

    private mutating func emit(from body: HearthBody) {
        let live = body.isLive
        let heat = live ? body.heat : 0.1
        add(HearthSpark(
            position: body.position + SIMD2(random.range(-0.55, 0.55) * body.radius, -body.radius * random.range(0.55, 0.95)),
            size: live ? random.range(1.1, 2.4) * (0.85 + 0.45 * heat) : random.range(0.8, 1.5),
            age: 0,
            life: live ? random.range(1.1, 2.3) : random.range(1.4, 2.6),
            heat: heat,
            velocity: live
                ? SIMD2(random.range(-14, 14), -random.range(34, 78) * (0.75 + 0.5 * heat))
                : SIMD2(random.range(-6, 6), -random.range(14, 30)),
            sway: random.range(0, 6.28)
        ))
    }

    private mutating func burst(at point: SIMD2<Double>, radius: Double, count: Int) {
        guard sparksRise else { return }
        for _ in 0..<count {
            let angle = random.range(0, 6.28)
            let speed = random.range(60, 190)
            let direction = SIMD2(cos(angle), sin(angle) * 0.7 - 0.6)
            add(HearthSpark(
                position: point + SIMD2(cos(angle), sin(angle)) * radius * 0.9,
                size: random.range(1.4, 3),
                age: 0,
                life: random.range(0.9, 1.9),
                heat: 1,
                velocity: direction * speed,
                sway: random.range(0, 6.28)
            ))
        }
    }

    private mutating func add(_ spark: HearthSpark) {
        guard sparks.count < sparkBudget else { return }
        sparks.append(spark)
    }

    static func arrange(live: [HearthMember], resting: [String], size: SIMD2<Double>) -> HearthArrangement {
        let ids = live.map(\.id) + resting
        let seeds = Dictionary(ids.map { ($0, HearthRandom.seed(for: $0)) }, uniquingKeysWith: { first, _ in first })
        return HearthArrangement(
            size: size,
            live: live.map { ($0.id, HearthHeat.of(viewers: $0.viewers ?? 0)) },
            resting: resting,
            seeds: seeds
        )
    }
}

@inline(__always) private func simdLength(_ value: SIMD2<Double>) -> Double {
    (value.x * value.x + value.y * value.y).squareRoot()
}

@inline(__always) private func simdLengthSquared(_ value: SIMD2<Double>) -> Double {
    value.x * value.x + value.y * value.y
}

@inline(__always) private func simdDot(_ lhs: SIMD2<Double>, _ rhs: SIMD2<Double>) -> Double {
    lhs.x * rhs.x + lhs.y * rhs.y
}
