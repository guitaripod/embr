import UIKit
import EmbrCore

/// The Library's actions wherever a clip or a past broadcast appears: the clip feed, a channel's Videos & Clips and the
/// Library itself, so each says the same words with the same symbols.
@MainActor
enum LibraryActions {
    static let savedSymbol = "star.fill"
    static let unsavedSymbol = "star"
    static let watchLaterSymbol = "clock.badge"
    static let keptSymbol = "clock.badge.checkmark.fill"

    static func saveTitle(saved: Bool) -> String {
        saved
            ? String(localized: "Remove from Library", comment: "Clip action")
            : String(localized: "Save to Library", comment: "Clip action")
    }

    static func watchLaterTitle(kept: Bool) -> String {
        kept
            ? String(localized: "Remove from Watch Later", comment: "Video action")
            : String(localized: "Watch Later", comment: "Video action")
    }

    /// Saves the clip or takes it out of the Library, with a haptic and a VoiceOver announcement; true when saved now.
    @discardableResult
    static func toggle(_ clip: Clip, library: LibraryStore = .shared) -> Bool {
        let saved = library.toggle(clip)
        Haptics.notify(saved ? .success : .warning)
        UIAccessibility.post(notification: .announcement, argument: saved
            ? String(localized: "Saved to Library", comment: "VoiceOver after saving a clip")
            : String(localized: "Removed from Library", comment: "VoiceOver after removing a clip"))
        return saved
    }

    @discardableResult
    static func toggle(_ video: VideoOnDemand, library: LibraryStore = .shared) -> Bool {
        let kept = library.toggle(video)
        Haptics.notify(kept ? .success : .warning)
        UIAccessibility.post(notification: .announcement, argument: kept
            ? String(localized: "Added to Watch Later", comment: "VoiceOver after keeping a video")
            : String(localized: "Removed from Watch Later", comment: "VoiceOver after letting a video go"))
        return kept
    }

    static func saveAction(_ clip: Clip, library: LibraryStore = .shared, then: (() -> Void)? = nil) -> UIAction {
        let saved = library.isSaved(clipID: clip.id)
        return UIAction(title: saveTitle(saved: saved), image: UIImage(systemName: saved ? "star.slash" : unsavedSymbol)) { _ in
            toggle(clip, library: library)
            then?()
        }
    }

    static func watchLaterAction(_ video: VideoOnDemand, library: LibraryStore = .shared, then: (() -> Void)? = nil) -> UIAction {
        let kept = library.isSaved(videoID: video.id)
        return UIAction(title: watchLaterTitle(kept: kept), image: UIImage(systemName: kept ? "clock.badge.xmark" : watchLaterSymbol)) { _ in
            toggle(video, library: library)
            then?()
        }
    }

    static func link(of clip: Clip) -> URL? {
        clip.url ?? URL(string: "https://clips.twitch.tv/\(clip.id)")
    }

    static func link(of video: VideoOnDemand) -> URL? {
        URL(string: "https://www.twitch.tv/videos/\(video.id)")
    }

    static func copyLinkAction(_ url: URL?) -> UIAction? {
        guard let url else { return nil }
        return UIAction(title: String(localized: "Copy Link", comment: "Clip feed menu"), image: UIImage(systemName: "link")) { _ in
            UIPasteboard.general.url = url
            Haptics.notify(.success)
        }
    }

    static func shareAction(_ url: URL?, from controller: UIViewController, sourceView: UIView?) -> UIAction? {
        guard let url else { return nil }
        return UIAction(title: String(localized: "Share", comment: "Clip feed button"), image: UIImage(systemName: "square.and.arrow.up")) { [weak controller] _ in
            guard let controller else { return }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = sourceView ?? controller.view
            if sourceView == nil {
                sheet.popoverPresentationController?.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 1, height: 1)
            }
            controller.present(sheet, animated: true)
        }
    }

    /// What the left time of a video reads as on its card: "1 hr 12 min left".
    static func remaining(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .short
        let text = formatter.string(from: max(60, seconds)) ?? ""
        return String(localized: "\(text) left", comment: "Time left in a video the viewer started")
    }
}
