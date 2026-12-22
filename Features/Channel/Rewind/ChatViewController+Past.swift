import EmbrCore
import UIKit

/// A chat whose picture went back in the stream.
extension ChatViewController {
    /// Says whether the chat went back with the picture or stays live meanwhile; nil when the picture is live. What the
    /// viewer writes goes to the live chat in any case, which the composer says while the list shows the past.
    func showPast(_ shown: PastChatPill.Shown?) {
        loadViewIfNeeded()
        guard shown != pastPill.shown else { return }
        pastPill.show(shown)
        lookTastePill.givesWay = shown != nil || !newMessagesPill.isHidden
        composerIfLoaded?.writesAhead = shown == .past
        onComposerSummaryChanged?()
        applyPillRoom()
    }

    /// Confirms a message that went to the live chat while the list shows the past, where it cannot be seen.
    func confirmSentAhead() {
        guard pastPill.shown == .past else { return }
        viewModel.noticeSubject.send(SystemNotice(text: String(localized: "Sent to live chat")))
    }

    /// Asks for more of the past once its oldest message is a screen away.
    func readPastBackIfNeeded() {
        guard pastPill.shown == .past, isPaused,
              collectionView.contentSize.height - collectionView.contentOffset.y < 2 * collectionView.bounds.height else { return }
        onReadsPastBack?()
    }

    func emptyText(for snapshot: ChatSnapshot) -> String {
        let query = (searchField.text ?? "").trimmingCharacters(in: .whitespaces)
        if !query.isEmpty { return String(localized: "No messages match “\(query)”") }
        switch snapshot.emptiness {
        case .loading: return String(localized: "Loading chat replay…")
        case .nothingWritten: return String(localized: "Nobody had written anything yet.")
        case nil: return isReadOnly ? String(localized: "Loading chat replay…") : String(localized: "Waiting for messages…")
        }
    }
}
