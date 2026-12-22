import AVFoundation
import os

/// Orders the players' audio session changes on one serial queue. Deactivation runs there
/// asynchronously so it never blocks the main thread, and an activation made after it was asked for
/// cancels it: a late `setActive(false)` would otherwise stop the audio of a player opened right
/// after the last one closed. An activation waits for a deactivation already under way, then runs.
enum HLSAudioSessionGate {
    private static let queue = DispatchQueue(label: "com.midgar.embr.hls-audio-session", qos: .userInitiated)
    private static let activations = OSAllocatedUnfairLock(initialState: 0)

    static func activate(_ change: () throws -> Void) throws {
        activations.withLock { $0 &+= 1 }
        try queue.sync(execute: change)
    }

    static func deactivate() {
        let asked = activations.withLock { $0 }
        queue.async {
            guard activations.withLock({ $0 }) == asked else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }
}
