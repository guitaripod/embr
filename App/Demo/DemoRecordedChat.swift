#if DEBUG
import EmbrCore
import Foundation

/// The chat of an invented stream before the page was opened: one line about every two and a half seconds, the same
/// ones at the same moment every time, handed out in pages as Twitch does.
nonisolated struct DemoRecordedChat: RecordedChatReading {
    private static let every: Double = 2.4

    func page(of recording: RunningRecording, at offset: Int, channelID: String) async throws -> RecordedChatPage {
        try await Task.sleep(for: .milliseconds(250))
        let first = Int((Double(offset) + 0.7) / Self.every) + 1
        let last = Int((Date().timeIntervalSince(recording.createdAt) - 2) / Self.every)
        let numbers = max(0, first - 15)..<max(first - 15, min(first + 41, last), 0)
        return RecordedChatPage(
            messages: numbers.map { message($0, of: recording, channelID: channelID) },
            hasEarlier: numbers.lowerBound > 0,
            hasLater: numbers.upperBound < last
        )
    }

    private func message(_ number: Int, of recording: RunningRecording, channelID: String) -> ChatMessage {
        var random = DemoRandom(seed: "past-\(channelID)-\(number)")
        let position = Int(random.next() % UInt64(DemoChat.chatters.count))
        let chatter = DemoChat.chatters[position]
        let line = DemoChat.general[Int(random.next() % UInt64(DemoChat.general.count))]
        return ChatMessage(
            id: "demo-past-\(channelID)-\(number)",
            channelID: channelID,
            timestamp: recording.createdAt.addingTimeInterval(Double(number) * Self.every + Double(random.next() % 1000) / 1000),
            author: DemoChat.user(chatter, index: position),
            fragments: [.text(line)],
            badges: DemoChatters.badges(of: chatter)
        )
    }
}
#endif
