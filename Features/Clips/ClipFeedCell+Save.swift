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
        showSaved(saved, bounces: announce)
        if let action = accessibilityCustomActions?.first, action.name != LibraryActions.saveTitle(saved: saved) {
            action.name = LibraryActions.saveTitle(saved: saved)
        }
        guard announce else { return }
        note(
            symbol: saved ? LibraryActions.savedSymbol : "star.slash",
            text: saved
                ? String(localized: "Saved to Library", comment: "VoiceOver after saving a clip")
                : String(localized: "Removed from Library", comment: "VoiceOver after removing a clip"))
    }
}
