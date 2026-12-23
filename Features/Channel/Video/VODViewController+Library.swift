import UIKit
import EmbrCore
import MidgarCore

/// A past broadcast and the Library: it starts where the viewer left it, notes how far they get as it plays, and the
/// clock in the bar keeps it to watch later.
extension VODViewController {
    /// Starts the video a few seconds before where the viewer left it, on any device, once it is playing.
    func resumeFromLibrary(library: LibraryStore = .shared) {
        guard let position = library.resumePosition(for: vod) else { return }
        video.resumeTarget = position
        MidgarLog.info("vod \(vod.id) resumes at \(Int(position)) s", category: .playback)
    }

    /// Notes the position once the video plays from where it was meant to start, so the first progress at zero before
    /// the resume seek never overwrites where the viewer left it.
    func noteProgress(_ progress: PlaybackProgress, flush: Bool = false, library: LibraryStore = .shared) {
        guard progress.isSeekable, video.resumeTarget == nil, progress.current >= 1 else { return }
        library.recordProgress(vod, position: progress.current, flush: flush)
    }

    func setUpWatchLaterButton() {
        let button = UIBarButtonItem(primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            LibraryActions.toggle(self.vod)
            self.updateWatchLaterButton()
        })
        let share = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"))
        share.accessibilityLabel = String(localized: "Share", comment: "Clip feed button")
        share.primaryAction = UIAction(image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak share] _ in
            guard let self else { return }
            ShareSheet.present(self.pageAtThisMoment, from: self, anchor: share)
        }
        navigationItem.rightBarButtonItems = [button, share]
        updateWatchLaterButton()
    }

    /// The broadcast's page at the moment on screen, a few seconds before it so the friend sees what led there.
    var pageAtThisMoment: SharePage { .video(vod, at: video.lastProgress.current - SharePage.runUp) }

    func updateWatchLaterButton(library: LibraryStore = .shared) {
        let kept = library.isSaved(videoID: vod.id)
        navigationItem.rightBarButtonItem?.image = UIImage(systemName: kept ? LibraryActions.keptSymbol : LibraryActions.watchLaterSymbol)
        navigationItem.rightBarButtonItem?.accessibilityLabel = LibraryActions.watchLaterTitle(kept: kept)
        navigationItem.rightBarButtonItem?.tintColor = kept ? Theme.accent : nil
    }
}
