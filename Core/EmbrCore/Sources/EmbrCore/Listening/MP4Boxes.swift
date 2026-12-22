import Foundation

/// Walks the boxes an MP4 file is made of, as far as they have arrived.
enum MP4Boxes {
    /// The first box at the front of `bytes` once all of it has arrived: its kind, its body and where it ends.
    static func next(in bytes: ArraySlice<UInt8>) -> (kind: String, body: ArraySlice<UInt8>, end: Int)? {
        let start = bytes.startIndex
        guard bytes.count >= 8 else { return nil }
        var size = number(bytes[start ..< start + 4]), header = 8
        if size == 1 {
            guard bytes.count >= 16 else { return nil }
            size = number(bytes[(start + 8) ..< (start + 16)])
            header = 16
        }
        guard size >= header, bytes.count >= size else { return nil }
        return (String(decoding: bytes[(start + 4) ..< (start + 8)], as: UTF8.self), bytes[(start + header) ..< (start + size)], start + size)
    }

    /// The bodies of every box of `kind` directly inside `bytes`.
    static func all(_ kind: String, in bytes: ArraySlice<UInt8>?) -> [ArraySlice<UInt8>] {
        guard var rest = bytes else { return [] }
        var bodies: [ArraySlice<UInt8>] = []
        while let next = next(in: rest) {
            if next.kind == kind { bodies.append(next.body) }
            rest = rest[next.end...]
        }
        return bodies
    }

    static func first(_ kind: String, in bytes: ArraySlice<UInt8>?) -> ArraySlice<UInt8>? {
        guard var rest = bytes else { return nil }
        while let next = next(in: rest) {
            if next.kind == kind { return next.body }
            rest = rest[next.end...]
        }
        return nil
    }

    static func number(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { $0 << 8 | Int($1) }
    }

    /// The number of `length` bytes that begins `offset` bytes into a box, nil when the box ends before it does.
    static func number(at offset: Int, length: Int, in body: ArraySlice<UInt8>) -> Int? {
        guard body.count >= offset + length else { return nil }
        return number(body.dropFirst(offset).prefix(length))
    }
}
