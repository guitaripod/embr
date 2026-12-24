import Foundation
import EmbrCore

struct ChatRow: Sendable, Hashable, Identifiable {
    var id: String { message.id }
    let message: ChatMessage
    var laidOut: LaidOutMessage?

    init(message: ChatMessage, laidOut: LaidOutMessage? = nil) {
        self.message = message
        self.laidOut = laidOut
    }

    func withModeration(_ state: ModerationState) -> ChatRow {
        guard message.moderation != state else { return self }
        var updated = message
        updated.moderation = state
        return ChatRow(message: updated, laidOut: laidOut)
    }

    static func == (lhs: ChatRow, rhs: ChatRow) -> Bool {
        lhs.message.id == rhs.message.id && lhs.message.moderation == rhs.message.moderation
            && lhs.message.translation == rhs.message.translation && lhs.message.readAloud == rhs.message.readAloud
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(message.id)
        hasher.combine(message.moderation)
        hasher.combine(message.translation)
        hasher.combine(message.readAloud)
    }
}

/// What arrived in a chat in one batch: how many new messages, and those that stand out for the viewer. A chat kept
/// open out of sight counts these as unread.
struct ChatActivity: Sendable {
    let added: Int
    let highlights: [ChatRow]
}

/// A thread laid out for its view: the root across the full width, the replies narrower beside the thread's line. A
/// reply that answers the root loses the line naming it, since the root is right above.
struct ChatThreadRows: Sendable {
    let rootID: String
    let root: ChatRow?
    let isRootRecalled: Bool
    let replies: [ChatRow]
    let participantCount: Int

    init(thread: ChatThread, rootLayout: MessageLayout, replyLayout: MessageLayout) {
        rootID = thread.rootID
        root = thread.root.map { ChatRow(message: $0, laidOut: rootLayout.layout($0)) }
        isRootRecalled = thread.isRootRecalled
        replies = thread.replies.map { reply in
            let shown = reply.reply?.parentMessageID == thread.rootID ? reply.withoutReplyLine() : reply
            return ChatRow(message: shown, laidOut: replyLayout.layout(shown))
        }
        participantCount = thread.participantCount
    }
}

struct ChatSnapshot: Sendable {
    let rows: [ChatRow]
    let isPaused: Bool
    let newCount: Int
    /// Set when the rows were laid out again at a new width: a diffable data source keeps the old
    /// value of a row it already holds, so the list has to be reloaded to show the new layout.
    let relayout: Bool
    /// How many of the messages that just arrived stand out for this viewer (a mention, a chosen word or user), for
    /// the sound and haptic. History loaded on opening never counts.
    let alerts: Int
    /// Why a chat shown as it was has no rows; nil for the live chat.
    let emptiness: Emptiness?

    enum Emptiness: Sendable {
        case loading, nothingWritten
    }

    init(rows: [ChatRow], isPaused: Bool, newCount: Int, relayout: Bool = false, alerts: Int = 0, emptiness: Emptiness? = nil) {
        self.rows = rows
        self.isPaused = isPaused
        self.newCount = newCount
        self.relayout = relayout
        self.alerts = alerts
        self.emptiness = emptiness
    }

    /// This snapshot, with what one before it that was never shown still has to say.
    func following(_ earlier: ChatSnapshot) -> ChatSnapshot {
        ChatSnapshot(rows: rows, isPaused: isPaused, newCount: newCount, relayout: relayout || earlier.relayout, alerts: alerts + earlier.alerts)
    }
}
