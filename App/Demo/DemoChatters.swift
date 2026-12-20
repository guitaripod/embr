#if DEBUG
import Foundation
import EmbrCore

/// The invented chatters as IVR would know them: how long each has followed and subscribed, the channel's chatter
/// count, and two months of logged lines for each, the same every launch.
enum DemoChatters {
    static func badges(of chatter: DemoChat.Chatter) -> [MessageBadge] {
        chatter.badges.map { set in
            MessageBadge(setID: set, id: set == "subscriber" ? "12" : "1", info: set == "subscriber" ? "\(months(chatter.login))" : nil)
        }
    }

    static func lookup(_ url: URL) -> Any? {
        let parts = url.pathComponents
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "api.ivr.fi":
            if parts.count == 6, parts[3] == "subage" { return subage(user: parts[4], channel: parts[5]) }
            if parts.last == "user", let login = query.first(where: { $0.name == "login" })?.value {
                var random = DemoRandom(seed: "count-" + login)
                return [["login": login, "chatterCount": 600 + Int(random.next() % 1400)]]
            }
        case "logs.ivr.fi":
            if parts.last == "list", let user = query.first(where: { $0.name == "user" })?.value, chatter(user) != nil {
                return ["availableLogs": recentMonths().map { ["year": "\($0.year)", "month": "\($0.month)"] }]
            }
            if parts.count == 7, parts[1] == "channel", parts[3] == "user", let year = Int(parts[5]), let month = Int(parts[6]) {
                return log(channel: parts[2], user: parts[4], month: ChatLogMonth(year: year, month: month))
            }
        default:
            break
        }
        return nil
    }

    /// Twitch users for the invented chatters' ids, so their pictures load like real ones.
    static func users(ids: [String]) -> [[String: Any]] {
        DemoChat.chatters.indices.compactMap { index in
            let user = DemoChat.user(DemoChat.chatters[index], index: index)
            guard ids.contains(user.id) else { return nil }
            return [
                "id": user.id, "login": user.login, "display_name": user.displayName,
                "profile_image_url": DemoWorld.avatarURL(login: user.login), "description": "Here for the chat.",
                "broadcaster_type": "", "created_at": "2019-04-01T12:00:00Z"
            ]
        }
    }

    /// Everyone connected to the invented chat: its chatters, then 2,400 people watching quietly.
    static func connected() -> [(id: String, login: String, name: String)] {
        let talkers = DemoChat.chatters.indices.map { index in
            let user = DemoChat.user(DemoChat.chatters[index], index: index)
            return (id: user.id, login: user.login, name: user.displayName)
        }
        let syllables = ["mo", "ka", "ri", "zen", "lu", "pix", "ta", "no", "vee", "jo", "sol", "fin"]
        var random = DemoRandom(seed: "connected")
        let quiet = (0..<2_400).map { index -> (id: String, login: String, name: String) in
            let name = (0..<3).map { _ in syllables[Int(random.next() % UInt64(syllables.count))] }.joined() + "\(index % 97)"
            return (id: "7\(100_000 + index)", login: name, name: name)
        }
        return talkers + quiet
    }

    private static func chatter(_ login: String) -> (DemoChat.Chatter, Int)? {
        guard let index = DemoChat.chatters.firstIndex(where: { $0.login == login.lowercased() }) else { return nil }
        return (DemoChat.chatters[index], index)
    }

    private static func months(_ login: String) -> Int {
        var random = DemoRandom(seed: "months-" + login)
        return 2 + Int(random.next() % 34)
    }

    private static func subage(user: String, channel: String) -> [String: Any] {
        var random = DemoRandom(seed: "follow-\(user)-\(channel)")
        let followed = Date().addingTimeInterval(-TimeInterval(120 + Int(random.next() % 1600)) * 86_400)
        guard let (chatter, _) = chatter(user), chatter.badges.contains("subscriber") else {
            return ["statusHidden": false, "followedAt": iso(followed), "streak": NSNull(), "cumulative": NSNull(), "meta": NSNull()]
        }
        let total = months(user)
        return [
            "statusHidden": false,
            "followedAt": iso(followed),
            "streak": ["months": max(1, total - Int(random.next() % 6))],
            "cumulative": ["months": total],
            "meta": ["type": random.next() % 5 == 0 ? "gift" : "paid", "tier": "1"],
        ]
    }

    private static func recentMonths() -> [ChatLogMonth] {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.dateComponents([.year, .month], from: Date())
        guard let year = now.year, let month = now.month else { return [] }
        let previous = month == 1 ? ChatLogMonth(year: year - 1, month: 12) : ChatLogMonth(year: year, month: month - 1)
        return [ChatLogMonth(year: year, month: month), previous]
    }

    /// A month of a chatter's lines, a few on each of a handful of days, mentioning other demo chatters now and then and
    /// reaching for the same few emotes, so the card's numbers have something to say.
    private static func log(channel: String, user: String, month: ChatLogMonth) -> [String: Any]? {
        guard let (chatter, index) = chatter(user) else { return nil }
        var random = DemoRandom(seed: "log-\(user)-\(channel)-\(month.year)-\(month.month)")
        let favorites = Array(DemoEmotes.sevenTV.shuffled(using: &random).prefix(2)) + [DemoEmotes.betterTTV[Int(random.next() % 6)]]
        let friends = DemoChat.chatters.filter { $0.login != chatter.login }.shuffled(using: &random).prefix(2)
        var start = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .gmt, year: month.year, month: month.month, day: 1, hour: 18).date ?? Date()
        let now = Date().addingTimeInterval(-3600)
        var lines: [[String: Any]] = []
        for day in 0..<(5 + Int(random.next() % 6)) {
            start = start.addingTimeInterval(TimeInterval(1 + random.next() % 4) * 86_400)
            guard start < now else { break }
            for line in 0..<(3 + Int(random.next() % 6)) {
                let stamp = start.addingTimeInterval(TimeInterval(line * 240 + Int(random.next() % 200)))
                var text = DemoChat.general[Int(random.next() % UInt64(DemoChat.general.count))]
                if random.next() % 3 == 0 { text = favorites[Int(random.next() % 3)] + " " + text }
                if random.next() % 4 == 0, let friend = friends.randomElement(using: &random) { text = "@\(friend.name) " + text }
                let id = "demo-log-\(user)-\(month.year)-\(month.month)-\(day)-\(line)"
                lines.append(["raw": raw(chatter: chatter, index: index, channel: channel, id: id, at: stamp, text: text), "text": text])
            }
        }
        return ["messages": lines]
    }

    private static func raw(chatter: DemoChat.Chatter, index: Int, channel: String, id: String, at date: Date, text: String) -> String {
        let user = DemoChat.user(chatter, index: index)
        let badges = badges(of: chatter)
        let tags = [
            "tmi-sent-ts=\(Int(date.timeIntervalSince1970 * 1000))",
            "id=\(id)",
            "user-id=\(user.id)",
            "display-name=\(chatter.name)",
            "badges=" + badges.map { "\($0.setID)/\($0.id)" }.joined(separator: ","),
            "badge-info=" + badges.compactMap { badge in badge.info.map { "\(badge.setID)/\($0)" } }.joined(separator: ","),
            "color=\(chatter.color)",
            "emotes=",
        ]
        return "@" + tags.joined(separator: ";") + " :\(chatter.login)!\(chatter.login)@\(chatter.login).tmi.twitch.tv PRIVMSG #\(channel) :\(text)"
    }

    private static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}

extension DemoRandom: RandomNumberGenerator {}
#endif
