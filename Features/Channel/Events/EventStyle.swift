import UIKit
import EmbrCore

/// The colours, symbols and words the poll and prediction card and its details page share, so both read the same.
@MainActor
enum EventStyle {
    static let predictionBlue = UIColor(red: 0.22, green: 0.55, blue: 1.0, alpha: 1)
    static let predictionPink = UIColor(red: 0.96, green: 0.30, blue: 0.65, alpha: 1)

    /// A poll's choices take the accent first and then hues far enough apart to tell apart in a thin bar; a two-way
    /// prediction keeps Twitch's blue and pink, and a prediction with more outcomes (Twitch paints them all blue) takes
    /// the poll's hues so each line of its race can be told apart.
    static func color(for tally: EventTally, row index: Int) -> UIColor {
        if tally.kind == .prediction, tally.rows.count == 2 {
            switch tally.rows[index].color?.uppercased() {
            case "PINK": return predictionPink
            case "BLUE": return predictionBlue
            default: return index == 0 ? predictionBlue : predictionPink
            }
        }
        let palette = choicePalette
        return palette[index % palette.count]
    }

    private static var choicePalette: [UIColor] {
        [
            Theme.accent,
            UIColor(red: 0.18, green: 0.75, blue: 0.85, alpha: 1),
            UIColor(red: 1.0, green: 0.62, blue: 0.18, alpha: 1),
            UIColor(red: 0.36, green: 0.82, blue: 0.46, alpha: 1),
            UIColor(red: 0.96, green: 0.36, blue: 0.56, alpha: 1),
            UIColor(red: 0.62, green: 0.56, blue: 1.0, alpha: 1),
        ]
    }

    static func symbol(for tally: EventTally) -> String {
        switch tally.kind {
        case .poll: "chart.bar.fill"
        case .prediction: "sparkles"
        }
    }

    static func kindName(_ tally: EventTally) -> String {
        switch tally.kind {
        case .poll: String(localized: "Poll")
        case .prediction: String(localized: "Prediction")
        }
    }

    /// One line on where the event stands, for the pill and for VoiceOver: who leads and by how much, or the result.
    static func standing(_ tally: EventTally) -> String {
        switch tally.phase {
        case .cancelled:
            return String(localized: "Cancelled, points refunded")
        case .ended:
            let winners = tally.winners
            if winners.isEmpty { return tally.kind == .poll ? String(localized: "No votes") : String(localized: "Ended") }
            if winners.count > 1 {
                return String(localized: "Tie: \(winners.map(\.title).formatted(.list(type: .and)))")
            }
            if tally.kind == .prediction, let ratio = winners[0].ratio {
                return String(localized: "\(winners[0].title) won · paid \(ratioText(ratio))")
            }
            return String(localized: "\(winners[0].title) wins with \(winners[0].percent)%")
        case .open, .closing, .locked:
            let leaders = tally.leaders
            guard let leader = leaders.first else {
                return tally.kind == .poll ? String(localized: "No votes yet") : String(localized: "No predictions yet")
            }
            if leaders.count > 1 { return String(localized: "Tied at \(leader.percent)%") }
            return String(localized: "\(leader.title) leads · \(leader.percent)%")
        }
    }

    /// The value on a row's right: its share, and for a prediction what a point returns.
    static func value(_ row: EventTally.Row) -> String {
        "\(row.percent)%"
    }

    /// The smaller line under a row's title: votes and voters, or points, predictors and the return.
    static func detail(_ row: EventTally.Row, kind: EventTally.Kind) -> String {
        switch kind {
        case .poll:
            var parts = [String(localized: "\(compact(row.count)) votes")]
            if row.people > 0, row.people != row.count { parts.append(String(localized: "\(compact(row.people)) voters")) }
            return parts.joined(separator: " · ")
        case .prediction:
            var parts = [String(localized: "\(compact(row.count)) pts"), String(localized: "\(compact(row.people)) people")]
            if let ratio = row.ratio { parts.append(ratioText(ratio)) }
            return parts.joined(separator: " · ")
        }
    }

    /// Twitch's way to write a return: 1:1.47.
    static func ratioText(_ ratio: Double) -> String {
        "1:" + ratio.formatted(.number.precision(.fractionLength(2)))
    }

    /// The facts under the rows: totals, how voting works and who stands out.
    static func footer(_ tally: EventTally) -> String {
        var parts: [String] = []
        switch tally.kind {
        case .poll:
            parts.append(String(localized: "\(compact(tally.total)) votes"))
            if tally.people > 0, tally.people != tally.total { parts.append(String(localized: "\(compact(tally.people)) voters")) }
            if tally.multichoice { parts.append(String(localized: "Pick several")) }
            if tally.channelPointsCost > 0 { parts.append(String(localized: "Extra votes \(compact(tally.channelPointsCost)) pts")) }
        case .prediction:
            parts.append(String(localized: "\(compact(tally.total)) points"))
            parts.append(String(localized: "\(compact(tally.people)) people"))
            if let top = tally.topContributor, top.amount > 0 {
                parts.append(String(localized: "Top \(top.name) \(compact(top.amount))"))
            }
        }
        return parts.joined(separator: " · ")
    }

    /// The clock's words when it is not counting: locked, closing, the result or cancelled.
    static func clockCaption(_ tally: EventTally) -> String? {
        switch tally.phase {
        case .open: nil
        case .closing: String(localized: "Closing")
        case .locked: String(localized: "Locked")
        case .ended: String(localized: "Results")
        case .cancelled: String(localized: "Cancelled")
        }
    }

    static func clockText(seconds: Int) -> String {
        seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// What VoiceOver reads for the whole card.
    static func accessibilityLabel(_ tally: EventTally, now: Double) -> String {
        var parts = [kindName(tally), tally.title, standing(tally)]
        if tally.phase == .open {
            let seconds = tally.secondsLeft(now: now)
            let left = Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
            parts.append(String(localized: "\(left) left"))
        } else if let caption = clockCaption(tally) {
            parts.append(caption)
        }
        return parts.joined(separator: ", ")
    }

    static func compact(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }
}
