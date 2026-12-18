import Foundation
import EmbrCore
import MidgarCore

/// What IVR's free services know about a chatter in a channel, for their card. Answers are kept in memory for ten
/// minutes so reopening a card asks nothing, and never written to disk: Embr keeps no chat logs of its own.
actor ChatterLookupClient {
    static let shared = ChatterLookupClient()

    /// A chatter's earlier messages in a channel, from logs.ivr.fi.
    struct LoggedHistory: Sendable {
        let messages: [ChatMessage]
        /// The service logs this channel and has lines from this chatter.
        let isLogged: Bool
        let months: [ChatLogMonth]
        /// More lines were logged than were read, so counts drawn from `messages` are a floor.
        let isPartial: Bool
    }

    private struct Entry<Value: Sendable>: Sendable {
        let value: Value
        let at: Date
    }

    private let transport: HTTPTransport
    private let lifetime: TimeInterval = 600
    private let monthsRead = 2
    private let messageLimit = 400
    private var tenures: [String: Entry<ChatterTenure?>] = [:]
    private var counts: [String: Entry<Int?>] = [:]
    private var histories: [String: Entry<LoggedHistory>] = [:]

    init(transport: HTTPTransport = URLSessionTransport.shared) {
        self.transport = transport
    }

    func tenure(user: String, channel: String) async -> ChatterTenure? {
        let key = "\(user.lowercased())@\(channel.lowercased())"
        if let cached = fresh(tenures[key]) { return cached }
        guard let url = ChatterLookup.tenureURL(user: user, channel: channel) else { return nil }
        let tenure = await body(url).flatMap(ChatterLookup.tenure(fromJSON:))
        tenures[key] = Entry(value: tenure, at: Date())
        return tenure
    }

    /// Everyone connected to the channel's chat, lurkers included, which no Twitch API gives a viewer.
    func chatterCount(channel: String) async -> Int? {
        let key = channel.lowercased()
        if let cached = fresh(counts[key]) { return cached }
        guard let url = ChatterLookup.channelURL(channel: channel) else { return nil }
        let count = await body(url).flatMap(ChatterLookup.chatterCount(fromJSON:))
        counts[key] = Entry(value: count, at: Date())
        return count
    }

    /// The chatter's messages from the newest two logged months, oldest first, at most 400.
    func history(user: String, channel: String, channelID: String) async -> LoggedHistory {
        let key = "\(user.lowercased())@\(channel.lowercased())"
        if let cached = fresh(histories[key]) { return cached }
        guard let listURL = ChatterLookup.logMonthsURL(user: user, channel: channel) else {
            return LoggedHistory(messages: [], isLogged: false, months: [], isPartial: false)
        }
        let months = await body(listURL).map(ChatterLookup.logMonths(fromJSON:)) ?? []
        let read = Array(months.prefix(monthsRead))
        var messages: [ChatMessage] = []
        for month in read.reversed() {
            guard let url = ChatterLookup.logURL(user: user, channel: channel, month: month),
                  let data = await body(url) else { continue }
            messages += ChatterLookup.logMessages(fromJSON: data, channelID: channelID)
        }
        let history = LoggedHistory(
            messages: Array(messages.suffix(messageLimit)),
            isLogged: !months.isEmpty,
            months: months,
            isPartial: months.count > read.count || messages.count > messageLimit
        )
        histories[key] = Entry(value: history, at: Date())
        MidgarLog.info("chatter history \(months.count) months, \(history.messages.count) messages", category: .chat)
        return history
    }

    private func fresh<Value>(_ entry: Entry<Value>?) -> Value? {
        guard let entry, Date().timeIntervalSince(entry.at) < lifetime else { return nil }
        return entry.value
    }

    private func body(_ url: URL) async -> Data? {
        do {
            let response = try await transport.send(HTTPRequest(method: .get, url: url, headers: ["Accept": "application/json"]))
            return response.isSuccess ? response.body : nil
        } catch {
            MidgarLog.notice("chatter lookup failed for \(url.host() ?? "?"): \(error)", category: .chat)
            return nil
        }
    }
}
