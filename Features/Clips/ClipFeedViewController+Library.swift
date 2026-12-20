import UIKit
import EmbrCore
import MidgarCore

/// Saving clips from the feed: the star on each page's rail, the star in the landscape dock, the menu and the S key all
/// keep the clip on screen in the Library or let it go.
extension ClipFeedViewController {
    func clipCellDidTapSave(_ cell: ClipFeedCell, clip: Clip) {
        toggleSave(clip)
    }

    func toggleSaveFromChrome() {
        guard let clip = currentClip else { return }
        toggleSave(clip)
    }

    @objc func toggleSaveKey() {
        toggleSaveFromChrome()
    }

    private func toggleSave(_ clip: Clip) {
        LibraryActions.toggle(clip, library: library)
        cell(for: clip.id)?.showChromeTemporarily()
        libraryChanged(announcing: clip.id)
    }

    /// Brings the stars on screen in line with the Library, after a save here, in another window or on another device.
    /// The page whose clip was just saved or let go says so over the clip.
    func libraryChanged(announcing clipID: String? = nil) {
        guard isViewLoaded else { return }
        for case let cell as ClipFeedCell in collectionView.visibleCells {
            guard let clip = cell.clip else { continue }
            let saved = library.isSaved(clipID: clip.id)
            if clip.id == clipID {
                cell.setSaved(saved, announce: true)
            } else if cell.isSaved != saved {
                cell.setSaved(saved, announce: false)
            }
        }
        updateSaveButton()
        updateMoreMenu()
    }
}
