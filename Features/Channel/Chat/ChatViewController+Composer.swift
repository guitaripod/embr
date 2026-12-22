import UIKit
import EmbrCore
import MidgarCore

extension ChatViewController: ChatInputViewDelegate {
    func chatInput(_ input: ChatInputView, didSubmit text: String) {
        Haptics.impact(.soft)
        input.beginSending(text)
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("/") {
            Task { [weak self] in
                guard let self else { return }
                let outcome = await self.viewModel.runCommand(text.trimmingCharacters(in: .whitespaces))
                if case .handled = outcome {
                    input.sendSucceeded(startsCooldown: false)
                    input.hideReply()
                } else {
                    self.performSend(text, input: input)
                }
            }
            return
        }
        performSend(text, input: input)
    }

    private func performSend(_ text: String, input: ChatInputView) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.viewModel.send(text)
                if result.isSent {
                    input.sendSucceeded()
                    self.confirmSentAhead()
                    if self.viewModel.currentReplyParentID == nil { input.hideReply() }
                } else {
                    Haptics.notify(.error)
                    input.sendFailed(result.dropReason ?? String(localized: "Message rejected"))
                }
            } catch {
                Haptics.notify(.error)
                input.sendFailed(Self.describe(error))
                MidgarLog.notice("Chat send failed: \(error)", category: .chat)
            }
            self.onComposerSummaryChanged?()
        }
    }

    private static func describe(_ error: Error) -> String {
        guard let apiError = error as? APIError else { return String(localized: "Failed to send") }
        switch apiError {
        case .unauthorized: return String(localized: "Sign in to chat")
        case .forbidden: return String(localized: "You can't send messages here")
        case .rateLimited: return String(localized: "Slow down — you're sending too fast")
        case .invalidRequest(let reason): return reason
        case .network: return String(localized: "Network error")
        case .timeout: return String(localized: "Timed out")
        default: return String(localized: "Failed to send")
        }
    }

    func chatInput(_ input: ChatInputView, suggestionsFor token: AutocompleteToken) -> [AutocompleteSuggestion] {
        switch token {
        case .emote(let query):
            return emoteSuggestions(matching: query)
        case .mention(let query):
            return mentionSuggestions(matching: query)
        }
    }

    func chatInputDidCancelReply(_ input: ChatInputView) {
        viewModel.setReply(parentID: nil)
        input.hideReply()
    }

    func beginReply(to message: ChatMessage) {
        guard !isAnonymous else { return }
        Haptics.impact(.light)
        viewModel.setReply(parentID: message.id)
        composer.showReply(displayName: message.author.displayName, text: message.plainText)
        DispatchQueue.main.async { [weak self] in
            self?.focusComposer()
        }
    }

    /// Every emote's lowercased name, shortest first, built once per catalog so a keystroke only scans it.
    static func suggestionIndex(for catalog: EmoteCatalog) -> [(key: String, emote: Emote)] {
        var seen = Set<String>()
        return (Array(catalog.channel.values) + Array(catalog.global.values))
            .filter { seen.insert($0.name).inserted }
            .map { (key: $0.name.lowercased(), emote: $0) }
            .sorted { $0.key.count != $1.key.count ? $0.key.count < $1.key.count : $0.key < $1.key }
    }

    /// Names starting with the query first, then names containing it, shortest first, twenty at most.
    private func emoteSuggestions(matching query: String) -> [AutocompleteSuggestion] {
        let lowered = query.lowercased()
        var prefixed: [Emote] = []
        var containing: [Emote] = []
        for entry in emoteIndex where entry.key.contains(lowered) {
            if entry.key.hasPrefix(lowered) {
                prefixed.append(entry.emote)
                if prefixed.count == 20 { break }
            } else if containing.count < 20 {
                containing.append(entry.emote)
            }
        }
        return (prefixed + containing).prefix(20).map { .emote($0) }
    }

    private func mentionSuggestions(matching query: String) -> [AutocompleteSuggestion] {
        let lowered = query.lowercased()
        return chatterIndex
            .filter { $0.key.contains(lowered) }
            .sorted { $0.key < $1.key }
            .prefix(20)
            .map { .mention(login: $0.key, displayName: $0.value) }
    }
}
