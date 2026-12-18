import Combine
import Foundation
import EmbrCore
import MidgarCore

/// A Founding Member look worn in the viewer's own chat for one channel visit a day (D60): picked in the fitting room,
/// put on when the next channel opens (or the one behind the fitting room), and folded back when that visit ends. Only
/// this device draws it: the flame, name colour and style go on the viewer's own messages, the chat font on the chat,
/// and the theme and accent on the channel page. The day is spent once the look has been worn.
@MainActor
final class LookTasteStore {
    static let shared = LookTasteStore()

    enum State: Equatable {
        case available
        case ready(SupporterLookChoice)
        case wearing(SupporterLookChoice)
        case spent
        case member
    }

    let changes = PassthroughSubject<Void, Never>()

    private var chosen: SupporterLookChoice?
    private var wearing: (choice: SupporterLookChoice, visit: ObjectIdentifier)?
    private let days: TasteDayStore
    private let supporter: SupporterStore
    private let now: () -> Date

    init(days: TasteDayStore = .live("look"), supporter: SupporterStore = .shared, now: @escaping () -> Date = Date.init) {
        self.days = days
        self.supporter = supporter
        self.now = now
    }

    var state: State {
        if supporter.isSupporter { return .member }
        if let wearing { return .wearing(wearing.choice) }
        if let chosen { return .ready(chosen) }
        #if DEBUG
        if let posedSpent { return posedSpent ? .spent : .available }
        #endif
        return days.isAvailable(now: now()) ? .available : .spent
    }

    /// The look the viewer's channel pages wear now, if any.
    var worn: SupporterLookChoice? {
        supporter.isSupporter ? nil : wearing?.choice
    }

    /// Keeps the look picked in the fitting room for the channel opened next, or the one already open behind it.
    func choose(_ choice: SupporterLookChoice) {
        switch state {
        case .available, .ready: break
        case .wearing, .spent, .member: return
        }
        chosen = choice
        MidgarLog.info("look taste chosen: \(choice.theme.rawValue), \(choice.badgeColor.rawValue), \(choice.nameStyle.rawValue), \(choice.chatFont.rawValue)", category: .supporter)
        changes.send()
    }

    /// Puts the chosen look on for this channel visit, on the viewer's own messages once their Twitch id is known.
    func visitBegan(_ visit: AnyObject) {
        guard let choice = chosen, wearing == nil, !supporter.isSupporter else { return }
        chosen = nil
        wearing = (choice, ObjectIdentifier(visit))
        days.save(HyperTasteDay(now()))
        SupporterLook.setTastedFont(choice.chatFont)
        changes.send()
        Task { [weak self] in
            guard let user = await AuthService.shared.currentUser(), let self, self.wearing?.visit == ObjectIdentifier(visit) else { return }
            SupporterDirectory.shared.wear(user.id, look: SupporterDirectory.Look(badge: choice.badgeColor.badge, color: choice.badgeColor, nameStyle: choice.nameStyle, number: nil))
            SupporterLook.setTastedFont(choice.chatFont)
        }
        MidgarLog.info("look taste worn", category: .supporter)
    }

    /// Folds the look back when the visit it was worn on ends.
    func visitEnded(_ visit: AnyObject) {
        guard wearing?.visit == ObjectIdentifier(visit) else { return }
        wearing = nil
        SupporterDirectory.shared.takeOff()
        SupporterLook.setTastedFont(nil)
        changes.send()
        MidgarLog.info("look taste folded back", category: .supporter)
    }

    #if DEBUG
    private var posedSpent: Bool?

    /// Poses the fitting room's taste row for a screenshot without touching the stored day.
    func poseForScreenshots(spent: Bool) {
        posedSpent = spent
        changes.send()
    }
    #endif
}
