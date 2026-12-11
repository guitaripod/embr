import MidgarCommerce
import MidgarCommerceUI
import UIKit

/// Embr's rating ask, made by the shared ``MidgarReviewPrompter`` at the end of a watch. A viewer who stayed on a live
/// stream for ``watchedAfter`` has had what Embr is for, and leaving it is the end of that episode: the ask comes over
/// the page they come back to, never over a playing video. A long watch carries the ask by itself; a shorter one asks
/// when another moment came shortly before it, such as an earlier watch or a channel just favorited, which is where
/// Embr's ratings came from when it asked at the second watched stream.
@MainActor
enum ReviewPrompt {
    nonisolated static let watchedAfter: TimeInterval = 3 * 60
    nonisolated static let longWatch: TimeInterval = 20 * 60

    static let policy: MidgarReviewPolicy = {
        let storage = MidgarReviewFileStorage(appID: EmbrMidgar.appID)
        LegacyReviewState.migrate(from: .standard, into: storage)
        return MidgarReviewPolicy(storage: storage)
    }()

    private static let prompter: MidgarReviewPrompter = {
        let prompter = MidgarReviewPrompter(policy: policy)
        prompter.onAsk = { WatchOffer.shared.noteRatingAsked() }
        return prompter
    }()

    /// Counts this launch and every return to Embr after a while away. Background audio and picture in picture keep
    /// Embr alive for days, so the returns are most of its visits.
    static func start() {
        prompter.start()
    }

    /// Reports a moment as it ends, over the screen it ended on.
    static func note(_ moment: MidgarReviewMoment?, from anchor: UIViewController?) {
        guard let moment else { return }
        prompter.note(moment, from: anchor)
    }

    /// What leaving a channel carries, from the longest stretch the visit spent on a stream confirmed live: nothing
    /// under ``watchedAfter``, a good ending after it and the peak after ``longWatch``.
    nonisolated static func watchMoment(liveFor seconds: TimeInterval) -> MidgarReviewMoment? {
        guard seconds >= watchedAfter else { return nil }
        return seconds >= longWatch ? .peak(.completion) : .good(.completion)
    }
}

/// The ask history Embr kept before MidgarReviewPolicy: a list of ask dates, and before that a flag with the app
/// version that had asked. A person who was asked recently must not be asked again the day the policy changes, so
/// the newest ask becomes the policy's last prompt the first time it runs.
enum LegacyReviewState {
    static let askDatesKey = "embr.review.askDates"
    static let legacyPromptedVersionKey = "embr.review.promptedVersion"
    static let migratedKey = "embr.review.migratedToMidgar"

    static func migrate(from defaults: UserDefaults, into storage: any MidgarReviewStorage, now: Date = Date()) {
        guard !defaults.bool(forKey: migratedKey) else { return }
        defaults.set(true, forKey: migratedKey)
        guard let lastAsk = lastAsk(in: defaults, now: now) else { return }
        var state = storage.load()
        guard state.lastPrompt == nil else { return }
        state.lastPrompt = lastAsk
        state.lastPromptedVersion = defaults.string(forKey: legacyPromptedVersionKey)
        storage.save(state)
    }

    /// The newest recorded ask, or `now` when only the old per-version flag survives, since its date was never kept.
    private static func lastAsk(in defaults: UserDefaults, now: Date) -> Date? {
        let dates = (defaults.array(forKey: askDatesKey) as? [Double] ?? []).map(Date.init(timeIntervalSince1970:))
        if let newest = dates.max() { return newest }
        return defaults.string(forKey: legacyPromptedVersionKey) == nil ? nil : now
    }
}
