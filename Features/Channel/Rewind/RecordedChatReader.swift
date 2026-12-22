import EmbrCore
import Foundation

/// Where the chat of a stream's running recording is read.
protocol RecordedChatReading: Sendable {
    func page(of recording: RunningRecording, at offset: Int, channelID: String) async throws -> RecordedChatPage
}

/// Reads it straight from Twitch, as the page reads the recording itself.
nonisolated struct RecordedChatReader: RecordedChatReading {
    private let transport: HTTPTransport

    init(transport: HTTPTransport = URLSessionTransport.shared) {
        self.transport = transport
    }

    /// The reader for this launch: an invented stream has an invented past.
    static func current() -> RecordedChatReading {
        #if DEBUG
        if DemoWorld.isActive { return DemoRecordedChat() }
        #endif
        return RecordedChatReader()
    }

    func page(of recording: RunningRecording, at offset: Int, channelID: String) async throws -> RecordedChatPage {
        let response = try await transport.send(RecordedChatPage.request(recording: recording.id, offset: offset))
        return try RecordedChatPage.read(response.body, channelID: channelID)
    }
}
