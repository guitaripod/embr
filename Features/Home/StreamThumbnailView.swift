import UIKit
import EmbrCore

/// A live stream's picture in a list. It keeps the last picture of the stream up while a newer one loads, fades a
/// picture it had to wait for in, and leaves a picture that is still current alone when its row is redrawn.
@MainActor
final class StreamThumbnailView: UIImageView {
    private let images: ImageLoading
    private var loading: Task<Void, Never>?
    private var requested: URL?

    init(images: ImageLoading) {
        self.images = images
        super.init(frame: .zero)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        backgroundColor = Theme.surface
        layer.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ url: URL, scale: CGFloat) {
        if let current = images.cachedImage(for: url) {
            stopLoading()
            requested = url
            if image !== current { image = current }
            return
        }
        guard requested != url || loading == nil else { return }
        stopLoading()
        if requested != url { image = images.earlierPreview(for: url) }
        requested = url
        loading = Task { [weak self, images] in
            let picture = await images.image(for: url, targetScale: scale)
            guard let self, !Task.isCancelled else { return }
            self.loading = nil
            guard let picture else { return }
            self.reveal(picture)
        }
    }

    func clear() {
        stopLoading()
        requested = nil
        image = nil
    }

    private func stopLoading() {
        loading?.cancel()
        loading = nil
    }
}
