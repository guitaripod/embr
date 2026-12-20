import UIKit
import EmbrCore

/// The star on a clip's rail that keeps it in the Library: filled in the accent once saved, with a note over the clip
/// when the viewer saves or lets it go.
extension ClipFeedCell {
    static func saveCaption(saved: Bool) -> String {
        saved
            ? String(localized: "Saved", comment: "Clip feed button, the clip is in the Library")
            : String(localized: "Save", comment: "Clip feed button, keeps the clip in the Library")
    }

    func setSaved(_ saved: Bool, announce: Bool) {
        isSaved = saved
        saveButton.set(
            symbol: saved ? LibraryActions.savedSymbol : LibraryActions.unsavedSymbol,
            title: Self.saveCaption(saved: saved),
            tint: saved ? Theme.accent : .white,
            bounces: announce)
        saveButton.accessibilityLabel = LibraryActions.saveTitle(saved: saved)
        if let action = accessibilityCustomActions?.first, action.name != LibraryActions.saveTitle(saved: saved) {
            action.name = LibraryActions.saveTitle(saved: saved)
        }
        guard announce else { return }
        notePill.show(
            symbol: saved ? LibraryActions.savedSymbol : "star.slash",
            text: saved
                ? String(localized: "Saved to Library", comment: "VoiceOver after saving a clip")
                : String(localized: "Removed from Library", comment: "VoiceOver after removing a clip"))
        notePill.layer.removeAllAnimations()
        notePill.alpha = 0
        UIView.animate(withDuration: Motion.reduced ? 0 : 0.18, delay: 0, options: [.beginFromCurrentState]) {
            self.notePill.alpha = 1
        } completion: { _ in
            UIView.animate(withDuration: Motion.reduced ? 0 : 0.25, delay: 1.1, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.notePill.alpha = 0
            }
        }
    }
}
