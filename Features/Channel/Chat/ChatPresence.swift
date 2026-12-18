import Combine
import Foundation
import EmbrCore

/// Who has been in a chat since it opened: every chatter the live messages and the backfill brought, counted once per
/// message, without the people the viewer blocked. It outlives the message buffer's trimming, so someone who spoke an
/// hour ago is still listed.
@MainActor
final class ChatPresence {
    /// Sent at most twice a second while chatters arrive.
    let changes = PassthroughSubject<Void, Never>()

    private(set) var roster = ChatRoster()
    private(set) var threads = ChatThreadIndex()
    private var seenIDs = Set<String>()
    private var seenOrder: [String] = []
    private var blocked = Set<String>()
    private var pendingChange = false
    private let seenLimit = 20_000

    func record(_ messages: [ChatMessage]) {
        let fresh = messages.filter { message in
            guard !blocked.contains(message.author.id) else { return false }
            guard !message.id.isEmpty else { return true }
            guard seenIDs.insert(message.id).inserted else { return false }
            seenOrder.append(message.id)
            return true
        }
        forgetOldIDs()
        guard !fresh.isEmpty else { return }
        roster.record(fresh)
        threads.record(fresh)
        announceChange()
    }

    func block(_ userIDs: Set<String>) {
        blocked.formUnion(userIDs)
        for id in userIDs {
            roster.remove(userID: id)
        }
        announceChange()
    }

    private func forgetOldIDs() {
        guard seenOrder.count > seenLimit else { return }
        let drop = seenOrder.count - seenLimit / 2
        for id in seenOrder.prefix(drop) {
            seenIDs.remove(id)
        }
        seenOrder.removeFirst(drop)
    }

    private func announceChange() {
        guard !pendingChange else { return }
        pendingChange = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self else { return }
            self.pendingChange = false
            self.changes.send()
        }
    }
}
