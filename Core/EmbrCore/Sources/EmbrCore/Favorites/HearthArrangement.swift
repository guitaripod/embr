import Foundation

/// A favorite as the hearth shows it: live with its audience, or resting.
public struct HearthMember: Sendable, Equatable, Hashable {
    public let id: String
    public let viewers: Int?

    public init(id: String, viewers: Int?) {
        self.id = id
        self.viewers = viewers
    }

    public var isLive: Bool { viewers != nil }

    /// A number in 0..<1 of the channel's own, the same on every launch and device.
    public var seed: Double { HearthRandom.seed(for: id) }
}

/// How hot a live channel burns, from its audience: a twentieth for an empty room, a quarter at 90 viewers, a half at
/// 990, three quarters at 9,990 and all of it from 99,990, so a small stream is still a fire and a huge one does not
/// swallow the hearth.
public enum HearthHeat {
    public static func of(viewers: Int) -> Double {
        let value = (log10(Double(max(viewers, 0)) + 10) - 1) / 4
        return min(max(value, 0.05), 1)
    }
}

/// Where every favorite rests in a hearth of a given size: the live ones in rows above the bed, hottest first and
/// nearest the middle, each row lower and narrower than the last; the resting ones as coals scattered across the
/// floor when they fit in one row, and in a mound on it when they do not.
/// Places never overlap, and a hearth with more coals than its floor holds keeps the first ones it is given.
public struct HearthArrangement: Sendable, Equatable {
    public struct Place: Sendable, Equatable {
        public let center: SIMD2<Double>
        public let radius: Double
    }

    public let size: SIMD2<Double>
    public let places: [String: Place]
    /// The y of the floor the coals rest on.
    public let floor: Double
    /// The y of the top of the coal mound, which is where the live channels' room ends.
    public let bedTop: Double
    /// The favorites the hearth has no room for: coals past what the floor holds, and on a crowded hearth the coolest
    /// live channels.
    public let overflow: Int

    static let sidePadding: Double = 14
    static let topPadding: Double = 8
    static let floorPadding: Double = 14
    static let labelRoom: Double = 37
    static let liveGap: Double = 12
    static let coalGap: Double = 5
    static let coalRows = 3
    static let largestCoal: Double = 21
    static let smallestCoal: Double = 11
    static let mostLive = 24

    /// - Parameters:
    ///   - live: the live channels, hottest first, with their heat.
    ///   - resting: the resting channels in the order the floor shows them, the first in the middle.
    public init(size: SIMD2<Double>, live: [(id: String, heat: Double)], resting: [String], seeds: [String: Double] = [:]) {
        self.size = size
        let width = max(size.x - 2 * Self.sidePadding, 40)
        let base = min(size.x, size.y * 1.4)
        let shownLive = Array(live.prefix(Self.mostLive))
        floor = size.y - Self.floorPadding
        var rowsAllowed = Self.coalRows
        while true {
            let coal = Self.coalSize(count: resting.count, width: width, rows: rowsAllowed)
            let shownCoals = Array(resting.prefix(coal.capacity))
            let mound = Self.mound(ids: shownCoals, radius: coal.radius, width: width, floor: floor, seeds: seeds)
            let moundTop = mound.values.map { $0.center.y - $0.radius }.min() ?? floor
            let room = (top: Self.topPadding, bottom: moundTop - 6)
            let crowded = rowsAllowed == 0
            if let rows = Self.liveRows(live: shownLive, width: width, room: room, base: base, smallestScale: crowded ? 0.3 : 0.55, seeds: seeds)
                ?? (crowded ? Self.liveRowsDroppingCoolest(live: shownLive, width: width, room: room, base: base, seeds: seeds) : nil) {
                overflow = resting.count - shownCoals.count + live.count - rows.count
                bedTop = moundTop
                places = mound.merging(rows) { _, live in live }
                return
            }
            rowsAllowed -= 1
        }
    }

    /// The largest coal that lets every resting channel lie on the floor in at most three rows, or the smallest coal
    /// and as many as fit.
    static func coalSize(count: Int, width: Double, rows: Int = coalRows) -> (radius: Double, capacity: Int) {
        guard count > 0, rows > 0 else { return (largestCoal, 0) }
        var radius = largestCoal
        while radius >= smallestCoal {
            let fits = moundCapacity(radius: radius, width: width, rows: rows)
            if fits >= count { return (radius, count) }
            radius -= 0.5
        }
        return (smallestCoal, moundCapacity(radius: smallestCoal, width: width, rows: rows))
    }

    static func moundCapacity(radius: Double, width: Double, rows: Int = coalRows) -> Int {
        (0..<rows).reduce(0) { $0 + rowCapacity(row: $1, radius: radius, width: width) }
    }

    /// Each row up the mound gives up a coal's width at each end, so the pile narrows as it rises.
    static func rowCapacity(row: Int, radius: Double, width: Double) -> Int {
        let usable = width - Double(row) * (2 * radius + coalGap)
        return max(Int((usable + coalGap) / (2 * radius + coalGap)), 0)
    }

    static func mound(ids: [String], radius: Double, width: Double, floor: Double, seeds: [String: Double]) -> [String: Place] {
        if !ids.isEmpty, ids.count <= rowCapacity(row: 0, radius: radius, width: width) {
            return scatter(ids: ids, radius: radius, width: width, floor: floor, seeds: seeds)
        }
        var places: [String: Place] = [:]
        var remaining = ids[...]
        let step = 2 * radius + coalGap
        let middle = sidePadding + width / 2
        var row = 0
        var below: (count: Int, shift: Double)?
        while !remaining.isEmpty, row < coalRows {
            let capacity = rowCapacity(row: row, radius: radius, width: width)
            let rowIDs = Array(remaining.prefix(capacity))
            remaining = remaining.dropFirst(rowIDs.count)
            let shift = below.map { nestingShift(count: rowIDs.count, below: $0, step: step) } ?? 0
            let y = floor - radius - Double(row) * step * 0.866
            for (slot, id) in centerOut(rowIDs).enumerated() {
                let seed = seeds[id] ?? 0.5
                let jitter = SIMD2((seed - 0.5) * coalGap * 0.6, (fract(seed * 7.31) - 0.5) * radius * 0.16)
                let x = middle + shift + (Double(slot) - Double(rowIDs.count - 1) / 2) * step
                places[id] = Place(center: SIMD2(x, y) + jitter, radius: radius)
            }
            below = (rowIDs.count, shift)
            row += 1
        }
        return places
    }

    /// Coals that fit on the floor in one row lie scattered across all of it rather than packed in the middle: each
    /// has an equal share of the floor in an order of their seeds, and lies somewhere in its share, so no two touch.
    static func scatter(ids: [String], radius: Double, width: Double, floor: Double, seeds: [String: Double]) -> [String: Place] {
        let share = width / Double(ids.count)
        let room = max(share - 2 * radius - coalGap, 0)
        let ordered = ids.sorted { (seeds[$0] ?? 0.5, $0) < (seeds[$1] ?? 0.5, $1) }
        var places: [String: Place] = [:]
        for (slot, id) in ordered.enumerated() {
            let seed = seeds[id] ?? 0.5
            let x = sidePadding + share * (Double(slot) + 0.5) + (fract(seed * 17.3) - 0.5) * room * 0.8
            let y = floor - radius + (fract(seed * 7.31) - 0.5) * radius * 0.16
            places[id] = Place(center: SIMD2(x, y), radius: radius)
        }
        return places
    }

    /// How far a row moves sideways so each coal sits in the hollow between two below it rather than on top of one:
    /// rows whose counts differ by an odd number nest already, the others move half a coal toward the middle.
    static func nestingShift(count: Int, below: (count: Int, shift: Double), step: Double) -> Double {
        guard (below.count - count).isMultiple(of: 2) else { return below.shift }
        return below.shift + (below.shift > 0 ? -step / 2 : step / 2)
    }

    /// The live channels in rows from the top of their room: the largest radius that fits them all, each sized by its
    /// heat, the hottest in the middle of the first row. Nil when they do not fit even at `smallestScale` of their size.
    static func liveRows(
        live: [(id: String, heat: Double)],
        width: Double,
        room: (top: Double, bottom: Double),
        base: Double,
        smallestScale: Double,
        seeds: [String: Double]
    ) -> [String: Place]? {
        guard !live.isEmpty else { return [:] }
        let smallest = min(max(base * 0.07, 20), 30)
        let largest = min(max(base * 0.16, 36), 62)
        let heats = live.map(\.heat)
        let coolest = heats.min() ?? 0
        let span = max((heats.max() ?? 1) - coolest, 0.0001)
        let natural = live.map { member -> Double in
            let relative = heats.count > 1 ? (member.heat - coolest) / span : 1
            let share = 0.45 * member.heat + 0.55 * relative
            return smallest + (largest - smallest) * share
        }
        let height = room.bottom - room.top
        var scale = 1.0
        while true {
            let radii = natural.map { $0 * scale }
            let rows = wrap(radii: radii, width: width)
            let stack = stackHeight(rows: rows, radii: radii, scale: scale)
            if stack <= height, !radii.contains(where: { 2 * $0 > width }) {
                return place(live: live, rows: rows, radii: radii, scale: scale, width: width, top: room.top + (height - stack) * 0.42, seeds: seeds)
            }
            scale -= 0.04
            if scale < smallestScale { return nil }
        }
    }

    /// The live channels that fit at the smallest size, hottest first, when even an empty floor leaves too little room
    /// for all of them.
    static func liveRowsDroppingCoolest(
        live: [(id: String, heat: Double)],
        width: Double,
        room: (top: Double, bottom: Double),
        base: Double,
        seeds: [String: Double]
    ) -> [String: Place] {
        var kept = live
        while !kept.isEmpty {
            kept.removeLast()
            if let rows = liveRows(live: kept, width: width, room: room, base: base, smallestScale: 0.3, seeds: seeds) { return rows }
        }
        return [:]
    }

    private static func place(
        live: [(id: String, heat: Double)],
        rows: [[Int]],
        radii: [Double],
        scale: Double,
        width: Double,
        top: Double,
        seeds: [String: Double]
    ) -> [String: Place] {
        var y = top
        var places: [String: Place] = [:]
        for (rowIndex, row) in rows.enumerated() {
            let rowRadius = row.map { radii[$0] }.max() ?? 0
            let ordered = centerOut(row)
            let rowWidth = ordered.reduce(0) { $0 + 2 * radii[$1] } + Double(max(ordered.count - 1, 0)) * liveGap
            let sway = rows.count > 1 ? (rowIndex.isMultiple(of: 2) ? -1.0 : 1.0) * min(liveGap, (width - rowWidth) / 2) * 0.5 : 0
            var x = sidePadding + (width - rowWidth) / 2 + sway
            for index in ordered {
                let radius = radii[index]
                let seed = seeds[live[index].id] ?? 0.5
                let lift = (fract(seed * 13.7) - 0.5) * min(rowRadius - radius + 4, 10)
                places[live[index].id] = Place(center: SIMD2(x + radius, y + rowRadius + lift), radius: radius)
                x += 2 * radius + liveGap
            }
            y += 2 * rowRadius + labelRoom(scale: scale)
        }
        return places
    }

    /// The room under a live channel for its name and audience, which keeps its size however small the discs are drawn.
    static func labelRoom(scale: Double) -> Double {
        labelRoom
    }

    /// Fills rows greedily in heat order, so the hottest channels share the first row.
    static func wrap(radii: [Double], width: Double) -> [[Int]] {
        var rows: [[Int]] = []
        var current: [Int] = []
        var used = 0.0
        for (index, radius) in radii.enumerated() {
            let need = 2 * radius + (current.isEmpty ? 0 : liveGap)
            if !current.isEmpty, used + need > width {
                rows.append(current)
                current = []
                used = 0
            }
            used += current.isEmpty ? 2 * radius : need
            current.append(index)
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }

    static func stackHeight(rows: [[Int]], radii: [Double], scale: Double) -> Double {
        rows.reduce(0) { total, row in total + 2 * (row.map { radii[$0] }.max() ?? 0) + labelRoom(scale: scale) }
    }

    /// The order to lay a row out from left to right so its first item sits in the middle, the second to its right,
    /// the third to its left and so on outwards.
    static func centerOut<T>(_ items: [T]) -> [T] {
        var left: [T] = []
        var right: [T] = []
        for (index, item) in items.enumerated() {
            if index == 0 { continue }
            if index.isMultiple(of: 2) { left.append(item) } else { right.append(item) }
        }
        guard let first = items.first else { return [] }
        return left.reversed() + [first] + right
    }

    static func fract(_ value: Double) -> Double { value - value.rounded(.down) }
}

/// A seeded generator, so every hearth with the same favorites moves the same way and a test can replay it.
struct HearthRandom: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }

    mutating func range(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * unit()
    }

    /// A number in 0..<1 that belongs to `id` alone and stays the same across launches.
    static func seed(for id: String) -> Double {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return Double(hash >> 11) / Double(UInt64(1) << 53)
    }
}
