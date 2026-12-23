import UIKit
import EmbrCore
import MidgarCore

extension ChatViewController {
    /// Puts `beam` along the chat's foot, or takes it away for nil. It shows only while the composer rests at the
    /// foot, under the messages, so they read over its glow.
    func setBeam(_ beam: ChatBeam?) {
        beamChoice = beam
        guard isViewLoaded else { return }
        updateBeam()
    }

    /// The chat's newest messages and its emotes, for the beam sheet's picture of this chat.
    var beamPreviewMessages: [ChatMessage] {
        Array(appliedRows.lazy.filter { $0.message.moderation == .visible }.suffix(4).map(\.message))
    }

    /// The beam stays built while the composer is open at the foot, resting behind the keyboard, so opening and
    /// closing the composer never takes it down and builds it again.
    func updateBeam() {
        guard hasRoomForBeam, let beamChoice else {
            if let beamView, !beamView.isHidden {
                MidgarLog.info("chat beam off: \(beamChoice == nil ? "none chosen" : "composer \(composerDock) \(placement)")", category: .chat)
            }
            beamView?.show(nil)
            beamView?.isHidden = true
            return
        }
        let beam = beamView ?? makeBeamView()
        beam.isHidden = false
        beam.show(beamChoice)
        beam.rest(placement != .foot && !beamRunsForCheck)
    }

    private var hasRoomForBeam: Bool { composerDock == .foot && (placement == .foot || composerOpen) || beamRunsForCheck }

    /// Whether the device check wants the beam to run although nobody is signed in, whose Log In bar takes its place.
    var beamRunsForCheck: Bool {
        #if DEBUG
        ScreenshotRouter.option("HearBeam") == "1"
        #else
        false
        #endif
    }

    private func makeBeamView() -> ChatBeamView {
        let beam = ChatBeamView()
        beam.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(beam, belowSubview: collectionView)
        NSLayoutConstraint.activate([
            beam.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            beam.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            beam.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            beam.heightAnchor.constraint(equalToConstant: ChatMetrics.beamStage),
        ])
        beamView = beam
        return beam
    }
}
