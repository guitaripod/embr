import AVFoundation
import MidgarCore

/// How the stream shares the device's sound with other apps and with a TV.
extension HLSVideoPlayer {
    /// A stream is a long-form video to iOS: a TV that plays it keeps it while this device makes sounds of its own or opens
    /// a clip somebody sent, which play here. Muted it plays beside other apps' sound instead, which long-form video may
    /// not, except on a TV, whose stream that would take away.
    func configureAudioSession() {
        let mixes = isMuted && !routesToTV
        guard mixes != mixesWithOthers else { return }
        do {
            try HLSAudioSessionGate.activate {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .moviePlayback, policy: mixes ? .default : .longFormVideo, options: mixes ? [.mixWithOthers] : [])
                try session.setActive(true)
            }
            mixesWithOthers = mixes
        } catch {
            MidgarLog.notice("HLS audio session activate failed: \(error.localizedDescription)", category: .playback)
        }
    }

    /// `setActive(false)` is a synchronous round-trip to the media server that can block the main
    /// thread for hundreds of milliseconds, so it runs off the main thread: closing the mini player
    /// must not stall the run loop.
    func deactivateAudioSession() {
        mixesWithOthers = nil
        HLSAudioSessionGate.deactivate()
    }
}
