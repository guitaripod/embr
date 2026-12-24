import Foundation

extension Sequence where Element == String {
    /// Facts about one thing with a dot between them, as in "@lumenfox · Partner". A line that has to end among them ends
    /// after a dot, so that none ever leads the next one.
    var dotted: String { joined(separator: "\u{00A0}· ") }
}
