import Combine
import Foundation
import EmbrCore
import MidgarCore

/// The one stream a day anyone can try Hyper Low Latency on (D60). The taste starts when the viewer asks for it on a
/// stream, is spent once that stream really plays in Hyper, and ends when the viewer leaves the stream. The day it was
/// spent is kept in the Keychain, which survives a reinstall, and in defaults; either one remembering today spends it.
@MainActor
final class HyperTasteStore {
    static let shared = HyperTasteStore()

    enum State: Equatable {
        case available
        case tasting(login: String)
        case spent
        case member
    }

    let changes = PassthroughSubject<Void, Never>()

    private(set) var tastingLogin: String?
    private let days: TasteDayStore
    private let supporter: SupporterStore
    private let now: () -> Date

    init(days: TasteDayStore = .live("hyper"), supporter: SupporterStore = .shared, now: @escaping () -> Date = Date.init) {
        self.days = days
        self.supporter = supporter
        self.now = now
    }

    var state: State {
        if supporter.isSupporter { return .member }
        if let tastingLogin { return .tasting(login: tastingLogin) }
        #if DEBUG
        if let posedSpent { return posedSpent ? .spent : .available }
        #endif
        return days.isAvailable(now: now()) ? .available : .spent
    }

    #if DEBUG
    private var posedSpent: Bool?

    /// Poses the taste for a screenshot without touching the stored day: `ready`, `spent`, or `tasting:<login>`.
    func poseForScreenshots(_ pose: String) {
        posedSpent = pose == "spent"
        if pose.hasPrefix("tasting:") { tastingLogin = String(pose.dropFirst("tasting:".count)) }
        changes.send()
    }
    #endif

    func isTasting(_ login: String) -> Bool {
        !supporter.isSupporter && tastingLogin == login
    }

    /// Starts the taste on this stream, if today's is still there.
    @discardableResult
    func start(on login: String) -> Bool {
        guard state == .available else { return false }
        tastingLogin = login
        MidgarLog.info("Hyper taste started on \(login)", category: .playback)
        changes.send()
        return true
    }

    /// Spends today's taste once the stream plays in Hyper, so a resolve that came back without Hyper costs nothing.
    func markPlaying(_ login: String) {
        guard tastingLogin == login else { return }
        let today = HyperTasteDay(now())
        guard !days.spentDays().contains(today) else { return }
        days.save(today)
        MidgarLog.info("Hyper taste spent for \(today.key)", category: .playback)
    }

    /// Ends the taste when its stream is left, or hands it back when the worker gave no Hyper link.
    func end(on login: String) {
        guard tastingLogin == login else { return }
        tastingLogin = nil
        changes.send()
    }
}
