import Foundation

/// How many times the usual speed or size something is, as in "1.5×".
enum TimesText {
    static func text(_ times: Double, decimals: ClosedRange<Int> = 0...2) -> String {
        times.formatted(.number.precision(.fractionLength(decimals))) + "×"
    }
}
