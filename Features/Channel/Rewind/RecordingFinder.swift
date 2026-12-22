import EmbrCore
import Foundation
import MidgarCore

/// A running recording this viewer may watch, with its master playlist read. The playlists it points to carry no pass, so
/// it stays good for as long as the stream is on.
nonisolated struct OpenRecording: Sendable {
    let recording: RunningRecording
    let master: URL
    let text: String
    let qualities: [StreamQuality]
}

/// Finds the recording Twitch is writing of a live stream, straight from Twitch and without anybody's account, as the
/// page reads the stream itself. A streamer who keeps no recordings, or keeps them for subscribers, has none to find.
nonisolated struct RecordingFinder: Sendable {
    private let transport: HTTPTransport

    init(transport: HTTPTransport = URLSessionTransport.shared) {
        self.transport = transport
    }

    func recording(of login: String) async -> OpenRecording? {
        do {
            guard let recording = try RunningRecording.read(try await transport.send(RunningRecording.request(login: login)).body) else { return nil }
            let pass = try GQLPlayback.vodAccessToken(from: try await transport.send(recording.passRequest).body)
            let master = recording.master(pass: pass)
            guard let text = await HLSPlaylistClient().playlist(at: master) else { return nil }
            let qualities = HLSPlaylistParser.qualities(text)
            return qualities.isEmpty ? nil : OpenRecording(recording: recording, master: master, text: text, qualities: qualities)
        } catch {
            MidgarLog.notice("rewind: no recording found: \(error.localizedDescription)", category: .playback)
            return nil
        }
    }
}
