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
    /// How far its picture has turned, in radians: a coal rolls as it moves along the floor and keeps the turn, a live
    /// channel spins when it is thrown and rights itself again.
    public internal(set) var angle: Double
    public internal(set) var velocity: SIMD2<Double>
    var targetHeat: Double
    var target: SIMD2<Double>
    var targetRadius: Double
    var spin: Double
    var isLeaving: Bool
    var isPressed: Bool
    /// True while a finger holds it, which moves it with the finger and lets nothing push it.
    var isHeld: Bool
    /// True while a live channel climbs to its place from the floor, when it passes over the others.
    var isTravelling: Bool
    /// Seconds a coal has stayed within ``HearthField/sleepReach`` of ``calmAt``; past ``HearthField/sleepAfter`` it
    /// sleeps.
    var calm: Double = 0
    var calmAt = SIMD2<Double>.zero
    /// A coal at rest on the floor or a pile: it stands still, takes no gravity and is pushed by nothing slow, until a
    /// finger, a hard knock or a change in the hearth wakes it. This is what lets a pile rest without trembling.
    var isAsleep = false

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

/// The favorites as a fire, in points with y downwards: live channels float in rows above the bed and rise into place
/// when they go live, the rest are coals that fall, bounce, roll and pile on the floor under gravity, sparks rise from
/// both, and a finger stirs the fire, pokes a favorite into a hop or picks one up and throws it. Live channels spring
/// towards their place in a ``HearthArrangement``, so a change in who is live is a movement and never a jump, and every
/// favorite collides with the others and with the walls, the floor and the ceiling ``headroom`` points above the
/// field. Pure and seeded: the same favorites and the same steps give the same fire, on any platform.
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
    /// Points above the field's top a thrown favorite may fly into before it meets the ceiling.
    public var headroom = 0.0

    private var members: [HearthMember] = []
    private var random: HearthRandom
    private var sparkDebt: [String: Double] = [:]
    private var bedDebt = 0.0
    private var finger: Finger?
    private var hand: Hand?
    private var lastStir = -Double.infinity
    private var leftover = 0.0

    private struct Finger: Sendable {
        var point: SIMD2<Double>
        var velocity: SIMD2<Double>
    }

    /// A finger holding a favorite: where it is, how fast it moves, and where on the favorite it took hold.
    private struct Hand: Sendable {
        let id: String
        var point: SIMD2<Double>
        var velocity: SIMD2<Double>
        let grip: SIMD2<Double>
    }

    static let stepLength = 1.0 / 120
    static let mostStepsPerFrame = 10
    static let stiffness = 30.0
    static let damping = 7.6
    static let ignitionLength = 1.8
    static let fingerReach = 84.0
    static let gravity = 1_500.0
    static let bounce = 0.46
    /// Below this closing speed a contact does not bounce, so a pile comes to rest instead of trembling.
    static let restingSpeed = 70.0
    static let fastestThrow = 3_200.0
    static let collisionPasses = 3
    static let sleepReach = 2.5
    static let sleepAfter = 0.3
    /// A knock closing faster than this wakes a sleeping coal.
    static let wakeSpeed = 90.0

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
        if finger != nil || hand != nil || time - lastStir < 0.6 { return true }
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
                    bodies[index].isTravelling = true
                    burst(at: bodies[index].position, radius: bodies[index].radius, count: 34)
                }
                if member.isLive, simdLength(bodies[index].target - place.center) > place.radius {
                    bodies[index].isTravelling = true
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
            bodies[index].isHeld = false
        }
        if let hand, !seen.contains(hand.id) { self.hand = nil }
        sparkDebt = sparkDebt.filter { seen.contains($0.key) }
        wakeAll()
        return ignited
    }

    /// A new favorite enters: a live one climbs out of the floor, a coal drops onto the floor from a little above it.
    private mutating func arrival(of member: HearthMember, heat: Double, place: HearthArrangement.Place, firstFill: Bool) -> HearthBody {
        let seed = HearthRandom.seed(for: member.id)
        let start: SIMD2<Double>
        if member.isLive {
            let x = firstFill ? place.center.x : size.x / 2 + random.range(-20, 20)
            start = SIMD2(x, size.y + place.radius * 1.2)
        } else {
            start = SIMD2(place.center.x, place.center.y - random.range(30, 120))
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
            angle: 0,
            velocity: SIMD2(0, member.isLive ? -120 : 0),
            targetHeat: heat,
            target: place.center,
            targetRadius: place.radius,
            spin: 0,
            isLeaving: false,
            isPressed: false,
            isHeld: false,
            isTravelling: member.isLive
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
        wakeAll()
    }

    /// Wakes every coal, for a change that can take away what one rests on.
    private mutating func wakeAll() {
        for index in bodies.indices {
            bodies[index].isAsleep = false
            bodies[index].calm = 0
        }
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
            bodies[index].angle = 0
            bodies[index].spin = 0
            bodies[index].isTravelling = false
            bodies[index].isAsleep = !bodies[index].isLive
            bodies[index].calm = 0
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

    /// A finger takes hold of `id` at `point`: from now on it follows the finger, wherever on it the finger landed.
    /// Returns false when there is nothing there to hold.
    @discardableResult
    public mutating func grab(_ id: String, at point: SIMD2<Double>) -> Bool {
        guard let index = bodies.firstIndex(where: { $0.id == id && !$0.isLeaving }) else { return false }
        release(throwing: .zero)
        wakeAll()
        bodies[index].isHeld = true
        bodies[index].isTravelling = false
        hand = Hand(id: id, point: point, velocity: .zero, grip: bodies[index].position - point)
        lastStir = time
        return true
    }

    /// The holding finger moved.
    public mutating func drag(to point: SIMD2<Double>, velocity: SIMD2<Double>) {
        guard hand != nil else { return }
        hand?.point = point
        hand?.velocity = velocity
        lastStir = time
    }

    /// The holding finger lifted at `velocity`, which the favorite keeps as it flies, up to the fastest throw.
    public mutating func release(throwing velocity: SIMD2<Double>) {
        guard let hand else { return }
        self.hand = nil
        guard let index = bodies.firstIndex(where: { $0.id == hand.id }) else { return }
        bodies[index].isHeld = false
        let speed = simdLength(velocity)
        let thrown = speed > Self.fastestThrow ? velocity * (Self.fastestThrow / speed) : velocity
        bodies[index].velocity = thrown
        bodies[index].spin += thrown.x / max(bodies[index].radius, 1) * 0.35
        wakeAll()
        lastStir = time
    }

    /// The id of the favorite a finger holds, or nil.
    public var heldID: String? { hand?.id }

    /// A tap on `id`: it hops up with a turn and throws a few sparks.
    public mutating func poke(_ id: String) {
        guard let index = bodies.firstIndex(where: { $0.id == id && !$0.isLeaving }) else { return }
        let side = random.range(-1, 1)
        let lift = bodies[index].isLive ? random.range(320, 420) : random.range(460, 620)
        wakeAll()
        bodies[index].velocity += SIMD2(side * 150, -lift)
        bodies[index].spin += side * 9
        burst(at: bodies[index].position, radius: bodies[index].radius, count: 12)
        lastStir = time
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
        collide()
        for index in bodies.indices {
            var body = bodies[index]
            contain(&body)
            rest(&body, dt: dt)
            bodies[index] = body
        }
        bodies.removeAll { $0.isLeaving && $0.presence <= 0 }
        if sparksRise { rise(dt) }
    }

    private func move(_ body: inout HearthBody, dt: Double) {
        body.radius += (body.targetRadius - body.radius) * min(dt * 7, 1)
        body.heat += (body.targetHeat - body.heat) * min(dt * 2.4, 1)
        body.presence = body.isLeaving ? max(body.presence - dt * 3.2, 0) : min(body.presence + dt * 2.4, 1)
        body.press += ((body.isPressed || body.isHeld ? 1 : 0) - body.press) * min(dt * 16, 1)
        body.glow += ((body.isLive ? 1 : 0) - body.glow) * min(dt * 2.2, 1)
        if body.ignitionAge.isFinite {
            body.ignitionAge += dt
            if body.ignitionAge > Self.ignitionLength * 2 { body.ignitionAge = .infinity }
        }
        if body.isHeld, let hand, hand.id == body.id {
            follow(&body, hand: hand, dt: dt)
            return
        }
        let pushed = finger.map { push(body, from: $0) } ?? .zero
        if body.isAsleep {
            guard simdLengthSquared(pushed) > 400 * 400 else { return }
            body.isAsleep = false
            body.calm = 0
        }
        var force: SIMD2<Double>
        if body.isLive {
            var anchor = body.target
            if drifts {
                let phase = body.seed * 40
                anchor += SIMD2(sin(time * 0.37 + phase), cos(time * 0.29 + phase * 1.3)) * body.radius * 0.09
            }
            force = (anchor - body.position) * Self.stiffness - body.velocity * Self.damping
            body.spin += (-Self.wrapped(body.angle) * 60 - body.spin * 9) * dt
            if body.isTravelling, simdLengthSquared(body.position - body.target) < body.radius * body.radius {
                body.isTravelling = false
            }
        } else {
            force = SIMD2(0, Self.gravity) - body.velocity * 0.12
            body.spin -= body.spin * 0.4 * dt
        }
        force += pushed
        body.velocity += force * dt
        body.position += body.velocity * dt
        body.angle += body.spin * dt
    }

    /// A held favorite stays under the finger where it was taken, and carries the finger's speed into what it hits.
    private func follow(_ body: inout HearthBody, hand: Hand, dt: Double) {
        let goal = hand.point + hand.grip
        body.velocity = (goal - body.position) / dt
        body.position = goal
        body.spin += (hand.velocity.x / max(body.radius, 1) * 0.2 - body.spin) * min(dt * 8, 1)
        body.angle += body.spin * dt
    }

    /// A coal that has stayed in one spot for a moment falls asleep there. It is judged by where it is rather than
    /// by its speed, so a coal wedged between others, which the collisions nudge back and forth, sleeps too.
    private func rest(_ body: inout HearthBody, dt: Double) {
        guard !body.isLive, !body.isHeld, !body.isLeaving, !body.isAsleep else { return }
        guard simdLengthSquared(body.position - body.calmAt) < Self.sleepReach * Self.sleepReach else {
            body.calm = 0
            body.calmAt = body.position
            return
        }
        body.calm += dt
        guard body.calm >= Self.sleepAfter else { return }
        body.isAsleep = true
        body.velocity = .zero
        body.spin = 0
    }

    /// Keeps a favorite between the walls, under the ceiling and on the floor, bouncing off each, and rolls a coal
    /// along the floor: the floor's friction slows it and its turn follows how far it went.
    private func contain(_ body: inout HearthBody) {
        let dt = Self.stepLength
        let left = body.radius + 4
        let right = max(size.x - body.radius - 4, left)
        if body.position.x < left {
            body.position.x = left
            if body.velocity.x < 0 { body.velocity.x = Self.bounced(body.velocity.x) }
        } else if body.position.x > right {
            body.position.x = right
            if body.velocity.x > 0 { body.velocity.x = Self.bounced(body.velocity.x) }
        }
        let ceiling = body.radius + 2 - headroom
        if body.position.y < ceiling {
            body.position.y = ceiling
            if body.velocity.y < 0 { body.velocity.y = Self.bounced(body.velocity.y) }
        }
        let arriving = body.isLive && (body.presence < 1 || body.isTravelling)
        let deepest = arriving ? size.y + body.radius * 2 : floor - body.radius + 2
        guard body.position.y >= deepest else { return }
        body.position.y = deepest
        if body.velocity.y > 0 { body.velocity.y = Self.bounced(body.velocity.y) }
        guard !body.isLive, !body.isHeld else { return }
        body.velocity.x -= body.velocity.x * min(dt * 2.2, 1)
        if abs(body.velocity.x) < 4 { body.velocity.x = 0 }
        body.spin = body.velocity.x / max(body.radius, 1)
    }

    /// The speed a favorite leaves a wall with: a share of the speed it came in with, or none below the resting speed.
    private static func bounced(_ speed: Double) -> Double {
        abs(speed) < restingSpeed ? 0 : -speed * bounce
    }

    /// An angle brought into -π...π, so a live channel rights itself the short way round.
    private static func wrapped(_ angle: Double) -> Double {
        let turn = 2 * Double.pi
        var value = angle.truncatingRemainder(dividingBy: turn)
        if value > Double.pi { value -= turn }
        if value < -Double.pi { value += turn }
        return value
    }

    private func push(_ body: HearthBody, from finger: Finger) -> SIMD2<Double> {
        let offset = body.position - finger.point
        let distance = simdLength(offset)
        let reach = Self.fingerReach + body.radius
        guard distance < reach else { return .zero }
        let closeness = 1 - distance / reach
        let away = distance > 0.001 ? offset / distance : SIMD2(0, -1)
        let weight = body.isLive ? 1.0 : 0.4
        return (away * closeness * closeness * 2600 + finger.velocity * closeness * 2.6) * weight
    }

    /// How hard a favorite is to move in a collision: a coal by its size, a live channel four times that since its
    /// place holds it, and a held one not at all.
    private static func inverseMass(_ body: HearthBody) -> Double {
        if body.isHeld || body.isAsleep { return 0 }
        let mass = body.radius * body.radius * (body.isLive ? 4 : 1)
        return 1 / max(mass, 1)
    }

    /// Every pair of favorites that touch is pushed apart and, if they were closing, bounces off each other (or comes
    /// to rest against the other below the resting speed). A live channel climbing to its place, or one fading in or
    /// out, passes over the others, so a crowd can never jam on the way.
    private mutating func collide() {
        guard bodies.count > 1 else { return }
        let solid = bodies.map { body in body.presence > 0.3 && !body.isLeaving && !body.isTravelling }
        wakeKnocked(solid)
        let masses = bodies.map(Self.inverseMass)
        for pass in 0..<Self.collisionPasses {
            for first in 0..<(bodies.count - 1) where solid[first] {
                for second in (first + 1)..<bodies.count where solid[second] {
                    let offset = bodies[second].position - bodies[first].position
                    let reach = bodies[first].radius + bodies[second].radius + 1
                    let squared = simdLengthSquared(offset)
                    guard squared < reach * reach else { continue }
                    let bothAsleep = bodies[first].isAsleep && bodies[second].isAsleep
                    let firstWeight = bothAsleep ? 1 : masses[first]
                    let secondWeight = bothAsleep ? 1 : masses[second]
                    let total = firstWeight + secondWeight
                    guard total > 0 else { continue }
                    let distance = squared.squareRoot()
                    let normal = distance > 0.0001 ? offset / distance : SIMD2(1, 0)
                    let overlap = reach - distance
                    bodies[first].position -= normal * overlap * firstWeight / total
                    bodies[second].position += normal * overlap * secondWeight / total
                    guard pass == 0, !bothAsleep else { continue }
                    let relative = bodies[second].velocity - bodies[first].velocity
                    let closing = simdDot(relative, normal)
                    guard closing < 0 else { continue }
                    let restitution = -closing > Self.restingSpeed ? Self.bounce : 0
                    let impulse = -(1 + restitution) * closing / total
                    bodies[first].velocity -= normal * impulse * firstWeight
                    bodies[second].velocity += normal * impulse * secondWeight
                    let tangent = SIMD2(-normal.y, normal.x)
                    let slide = simdDot(relative, tangent)
                    bodies[first].spin += slide / max(bodies[first].radius, 1) * 0.25 * firstWeight / total
                    bodies[second].spin -= slide / max(bodies[second].radius, 1) * 0.25 * secondWeight / total
                }
            }
        }
    }

    /// A sleeping coal wakes when something touching it closes on it faster than the wake speed or holds it, and when
    /// nothing is left under it: off the floor, a coal sleeps only while another favorite touches it from below.
    private mutating func wakeKnocked(_ solid: [Bool]) {
        guard bodies.contains(where: \.isAsleep) else { return }
        for index in bodies.indices where bodies[index].isAsleep && !isSupported(index, solid: solid) {
            bodies[index].isAsleep = false
            bodies[index].calm = 0
        }
        for first in bodies.indices where solid[first] && !bodies[first].isAsleep {
            for second in bodies.indices where second != first && solid[second] && bodies[second].isAsleep {
                let offset = bodies[second].position - bodies[first].position
                let reach = bodies[first].radius + bodies[second].radius + 2
                guard simdLengthSquared(offset) < reach * reach else { continue }
                let distance = max(simdLength(offset), 0.0001)
                let closing = simdDot(bodies[first].velocity, offset / distance)
                let held = bodies[first].isHeld
                guard closing > Self.wakeSpeed || held else { continue }
                bodies[second].isAsleep = false
                bodies[second].calm = 0
            }
        }
    }

    private func isSupported(_ index: Int, solid: [Bool]) -> Bool {
        let body = bodies[index]
        if body.position.y >= floor - body.radius - 1 { return true }
        return bodies.indices.contains { other in
            guard other != index, solid[other] else { return false }
            let below = bodies[other]
            let offset = below.position - body.position
            let reach = body.radius + below.radius + 2
            return offset.y > body.radius * 0.2 && simdLengthSquared(offset) < reach * reach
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
