import Foundation

/// Carries a playing live stream over from one Twitch session to the next without the player noticing. A session runs out
/// after about twenty minutes, and a stream that is loaded again for a new one stands still for a moment and may begin
/// with an ad.
///
/// Both sessions list the same pieces of the same broadcast, told apart only by their addresses and, in a session that
/// began with an ad, by their numbers. The player takes neither changing under it, so a piece it was already given keeps
/// its address, and every later one comes from the new session under the numbers the old one would have used. A new
/// session that is still in its ad, or lists too little of the broadcast yet, is not joined, and the old one goes on.
///
/// One of these follows one variant for as long as its item plays, over as many sessions as that takes.
public nonisolated struct SessionHandover: Sendable, Equatable {
    private struct Piece: Sendable, Equatable {
        var uri: String
        var date: Double
        var map: String?
    }

    private struct Block {
        var sequence: Int
        var tags: [String]
        var piece: Piece

        var isAd: Bool { tags.contains { $0.hasPrefix("#EXTINF") && $0.contains("Amazon") } }
    }

    private var given: [Int: Piece] = [:]
    private var first = 0
    private var newest = 0
    /// The ads the sessions joined so far began with. The player showed the broadcast meanwhile, so it never hears of them.
    private var passedAds: Set<String> = []
    /// What is added to the numbers of the session that is read now.
    public private(set) var shift = 0

    /// How much of the last list a new session has to list: with less it may lack a piece the player has yet to load.
    private static let share = 0.6
    /// How far apart two sessions may date the same piece.
    private static let tolerance = 0.25
    /// How many pieces behind the newest are remembered.
    private static let memory = 64

    public init() {}

    /// Whether the player has been given this variant at all.
    public var hasBegun: Bool { !given.isEmpty }

    /// Takes in a playlist as the player was given it.
    public mutating func note(_ playlist: String) {
        let blocks = Self.read(playlist.components(separatedBy: "\n")).blocks
        guard let start = blocks.first?.sequence, let end = blocks.last?.sequence else { return }
        for block in blocks { given[block.sequence] = block.piece }
        first = start
        newest = end
        given = given.filter { $0.key > end - Self.memory }
    }

    /// The next session's playlist as the player may be given it in place of this one's, or nil while that would not do.
    /// `playlist` is what `LivePlaylistRewriter` made of a reload in the next session, which is the one read from then on.
    public mutating func join(_ playlist: String) -> String? {
        let blocks = Self.read(playlist.components(separatedBy: "\n")).blocks
        guard let last = blocks.last, Double(blocks.count) >= Double(newest - first + 1) * Self.share,
              !blocks.contains(where: \.isAd), let shift = found(in: blocks), last.sequence + shift >= newest else { return nil }
        self.shift = shift
        passedAds = Set(playlist.components(separatedBy: "\n").compactMap(Self.ad(in:)))
        return follow(playlist)
    }

    /// Goes over to the next session by what another of its variants found out: a session numbers all of them alike.
    public mutating func move(by shift: Int) {
        self.shift = shift
    }

    /// A reload in the session that is read now, as the player may be given it.
    public mutating func follow(_ playlist: String) -> String {
        let (header, blocks, trailer) = Self.read(playlist.components(separatedBy: "\n").filter { Self.ad(in: $0).map(passedAds.contains) != true })
        guard !blocks.isEmpty else { return playlist }
        let out = Self.written(header, carried(blocks, by: shift), trailer)
        note(out)
        return out
    }

    /// How the next session's numbers differ from the ones the player knows, by the newest piece both have.
    private func found(in blocks: [Block]) -> Int? {
        let known = given.sorted { $0.key > $1.key }
        for block in blocks.reversed() {
            guard let match = known.first(where: { abs($0.value.date - block.piece.date) < Self.tolerance }) else { continue }
            return match.key - block.sequence
        }
        return nil
    }

    /// The pieces under the numbers and, where the player has them, the addresses it knows, without the ones its own list
    /// had already let go.
    private func carried(_ blocks: [Block], by shift: Int) -> [Block] {
        blocks.compactMap { block in
            var block = block
            block.sequence += shift
            guard block.sequence >= first else { return nil }
            if let known = given[block.sequence] { block.piece = known }
            return block
        }
    }

    private static func written(_ header: [String], _ blocks: [Block], _ trailer: [String]) -> String {
        var out = header.map { line in
            line.hasPrefix(sequenceTag) ? sequenceTag + String(blocks.first?.sequence ?? 0) : line
        }
        var map: String?
        for block in blocks {
            if let own = block.piece.map, own != map {
                out.append(own)
                map = own
            }
            out += block.tags
            out.append(block.piece.uri)
        }
        return (out + trailer).joined(separator: "\n")
    }

    private static let sequenceTag = "#EXT-X-MEDIA-SEQUENCE:"

    /// Takes a media playlist apart: what stands before its first piece, the pieces with their tags, and the rest.
    private static func read(_ lines: [String]) -> (header: [String], blocks: [Block], trailer: [String]) {
        var header: [String] = [], blocks: [Block] = [], tags: [String] = []
        var sequence = LivePlaylistRewriter.mediaSequence(lines), position = 0.0, duration: Double?, map: String?
        for line in lines {
            if line.hasPrefix("#EXT-X-MAP:") {
                map = line
            } else if let length = duration, !line.isEmpty, !line.hasPrefix("#") {
                blocks.append(Block(sequence: sequence, tags: tags, piece: Piece(uri: line, date: position, map: map)))
                sequence += 1
                position += length
                (tags, duration) = ([], nil)
            } else if blocks.isEmpty, tags.isEmpty, !belongsToPiece(line) {
                header.append(line)
            } else {
                if line.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:") {
                    position = LivePlaylistRewriter.date(String(line.dropFirst("#EXT-X-PROGRAM-DATE-TIME:".count)))?.timeIntervalSince1970 ?? position
                } else if line.hasPrefix("#EXTINF:") {
                    duration = LivePlaylistRewriter.duration(of: line)
                }
                tags.append(line)
            }
        }
        return (header, blocks, tags)
    }

    /// What a line that tells of an ad calls it, nil for any other line.
    private static func ad(in line: String) -> String? {
        LiveAdStripper.isAdDaterange(line) ? LiveAdStripper.attribute("ID", in: line) : nil
    }

    private static func belongsToPiece(_ line: String) -> Bool {
        line == "#EXT-X-DISCONTINUITY" || line.hasPrefix("#EXTINF:") || line.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:")
    }
}
