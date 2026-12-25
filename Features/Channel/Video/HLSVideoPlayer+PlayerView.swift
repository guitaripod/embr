import AVFoundation
import Combine
import UIKit

extension HLSVideoPlayer {
    /// The picture. When what plays is changed the player layer goes black until the next item has a frame, so the last
    /// picture stands over it for that time.
    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }

        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        var player: AVPlayer? {
            get { playerLayer.player }
            set { playerLayer.player = newValue }
        }

        private var held: UIView?
        private var readiness: NSKeyValueObservation?
        private var patience: DispatchWorkItem?
        private static let longestHold: TimeInterval = 5
        private var landing: AnyCancellable?
        private static let longestLanding: TimeInterval = 2

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            playerLayer.videoGravity = .resizeAspect
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        /// Keeps what is on screen standing until the layer has a picture of its own again.
        func holdPicture() {
            guard window != nil, playerLayer.isReadyForDisplay, let still = snapshotView(afterScreenUpdates: false) else { return }
            held?.removeFromSuperview()
            still.frame = bounds
            still.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            still.isUserInteractionEnabled = false
            insertSubview(still, at: 0)
            held = still
            readiness = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] _, change in
                guard change.newValue == true else { return }
                DispatchQueue.main.async { self?.letGo() }
            }
            patience?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.letGo() }
            patience = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestHold, execute: work)
        }

        /// Runs `body` once the layer shows a frame of the stream, or after a while without one. Until then what stands behind
        /// this view is seen through it.
        func whenReady(_ body: @escaping () -> Void) {
            guard !playerLayer.isReadyForDisplay else { return body() }
            backgroundColor = .clear
            var isDone = false
            let finish = { [weak self] in
                guard !isDone else { return }
                isDone = true
                self?.landing = nil
                self?.backgroundColor = .black
                body()
            }
            landing = playerLayer.publisher(for: \.isReadyForDisplay).filter { $0 }.first()
                .receive(on: DispatchQueue.main)
                .sink { _ in finish() }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestLanding) { finish() }
        }

        private func letGo() {
            readiness = nil
            patience?.cancel()
            patience = nil
            guard let still = held else { return }
            held = nil
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                still.alpha = 0
            } completion: { _ in
                still.removeFromSuperview()
            }
        }
    }
}
