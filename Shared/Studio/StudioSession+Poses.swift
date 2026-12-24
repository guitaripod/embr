#if DEBUG
import EmbrCore
import Foundation

extension StudioSession {
    /// Puts the sample stream at one of its moments, for a picture of it.
    func pose(_ moment: String) {
        let now = Date()
        switch moment {
        case "raid":
            apply(.raid(StudioRaid(raiderID: "sample-nightjar", raiderName: "Nightjar", raiderLogin: "nightjar", viewers: 312, profileImageURL: nil)), at: now)
        case "gift":
            apply(.giftBomb(StudioGiftBomb(id: "shot-gift", gifterID: "sample-copperlark", gifterName: "copperlark", count: 10, tier: .one)), at: now)
        case "hype":
            apply(.hypeTrain(StudioHypeTrain(id: "shot-hype", phase: .running, level: 3, progress: 680, goal: 1000, total: 2680, expiresAt: now.addingTimeInterval(221), topContributors: [StudioContributor(userName: "copperlark", kind: .subscription, total: 5000), StudioContributor(userName: "quillandmoss", kind: .bits, total: 500)], isGolden: false)), at: now)
        case "poll":
            apply(.poll(StudioPoll(id: "shot-poll", title: "Next painting?", choices: [StudioChoice(id: "a", title: "Stormy harbour", votes: 58), StudioChoice(id: "b", title: "Northern lights", votes: 31), StudioChoice(id: "c", title: "Foggy forest", votes: 11)], endsAt: now.addingTimeInterval(80), phase: .open)), at: now)
        case "prediction":
            apply(.prediction(StudioPrediction(id: "shot-prediction", title: "Does the lighthouse get its light tonight?", outcomes: [StudioChoice(id: "y", title: "Yes", votes: 41_200), StudioChoice(id: "n", title: "Not yet", votes: 18_900)], locksAt: now.addingTimeInterval(95), phase: .open)), at: now)
        case "adrun":
            apply(.adBreakBegan(StudioAdBreak(startedAt: now.addingTimeInterval(-18), duration: 90, isAutomatic: true)), at: now)
        case "adsoon": seedAdForScreenshot(nextIn: 48)
        case "offline": showOfflineForScreenshot()
        case "spam": warnForScreenshot(ofSpam: true)
        case "away": warnForScreenshot(away: 12 * 60)
        default: break
        }
    }
}
#endif
