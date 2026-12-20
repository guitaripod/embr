import Foundation

/// Whether Twitch kept a message out of chat because the sender is banned or timed out there. Embr never tells a
/// viewer that: such a message is drawn in their own chat as if it went out.
public enum ChatSilence {
    /// Reads Helix's `drop_reason`, as `SendResult.dropReason` carries it (`"code: message"`).
    public static func isSilenced(dropReason: String?) -> Bool {
        guard let dropReason else { return false }
        let code = dropReason.split(separator: ":", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        return code.contains("banned") || code.contains("timedout") || code.contains("timed_out")
            || code.contains("timeout") || code == "msg_channel_blocked"
    }
}
