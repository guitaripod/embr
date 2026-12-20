import Combine
import EmbrCore
import Foundation
import Testing

@testable import Embr

@MainActor
private final class Switches {
    var isMember = false
    var isOn = true
    let memberChanges = PassthroughSubject<Void, Never>()
    let settingChanges = PassthroughSubject<Void, Never>()
}

@MainActor
private struct Rig {
    let suite = "ChatBeamStoreTests-\(UUID().uuidString)"
    let switches = Switches()
    var now = ISO8601DateFormatter().date(from: "2026-12-20T12:00:00Z")!

    var defaults: UserDefaults {
        UserDefaults(suiteName: suite)!
    }

    func store() -> ChatBeamStore {
        let switches = switches
        let now = now
        return ChatBeamStore(
            defaults: defaults,
            days: .local("beam", suite: suite),
            isMember: { switches.isMember },
            memberChanges: switches.memberChanges.eraseToAnyPublisher(),
            isOn: { switches.isOn },
            settingChanges: switches.settingChanges.eraseToAnyPublisher(),
            now: { now }
        )
    }

    func clean() {
        defaults.removePersistentDomain(forName: suite)
    }
}

private final class Visit {}

private let campfire = ChatBeam.template(id: "campfire")!
private let storm = ChatBeam.template(id: "storm")!

@MainActor
@Suite struct ChatBeamStoreTests {
    @Test func everyoneHasTheStandardBeamAndCanTurnItOff() {
        let rig = Rig()
        defer { rig.clean() }
        let beams = rig.store()
        let visit = Visit()
        #expect(beams.beam(for: visit) == .standard)
        rig.switches.isOn = false
        #expect(beams.beam(for: visit) == nil)
    }

    @Test func onlyAMemberKeepsABeamButTheSheetRemembersTheLastTried() {
        let rig = Rig()
        defer { rig.clean() }
        let beams = rig.store()
        let visit = Visit()
        beams.save(campfire)
        #expect(beams.beam(for: visit) == .standard)
        #expect(beams.startingBeam == campfire)
        #expect(rig.store().startingBeam == campfire, "kept across launches")

        rig.switches.isMember = true
        beams.save(storm)
        #expect(beams.beam(for: visit) == storm)
        #expect(rig.store().beam(for: visit) == storm, "a member's beam is kept across launches")
    }

    @Test func todaysTasteIsWornOnOneVisitAndOnlyOnce() {
        let rig = Rig()
        defer { rig.clean() }
        let beams = rig.store()
        let visit = Visit()
        let other = Visit()
        #expect(beams.taste == .available)
        #expect(!beams.wear(.standard, on: visit), "the standard beam is no taste")
        #expect(beams.wear(campfire, on: visit))
        #expect(beams.taste == .wearing(campfire))
        #expect(beams.beam(for: visit) == campfire)
        #expect(beams.beam(for: other) == .standard, "worn on this stream only")
        #expect(!beams.wear(storm, on: visit))

        beams.visitEnded(other)
        #expect(beams.beam(for: visit) == campfire, "another page closing leaves it on")
        beams.visitEnded(visit)
        #expect(beams.beam(for: visit) == .standard)
        #expect(beams.taste == .spent)
        #expect(rig.store().taste == .spent, "the day stays spent across launches")
    }

    @Test func aTastePickedInSettingsGoesOnTheNextStream() {
        let rig = Rig()
        defer { rig.clean() }
        let beams = rig.store()
        #expect(beams.wear(storm, on: nil))
        #expect(beams.taste == .ready(storm))
        #expect(rig.store().taste == .available, "nothing is spent until it is worn")
        let visit = Visit()
        beams.visitBegan(visit)
        #expect(beams.beam(for: visit) == storm)
        #expect(beams.taste == .wearing(storm))
    }

    @Test func aPurchaseKeepsTheBeamItWasFor() async {
        let rig = Rig()
        defer { rig.clean() }
        let beams = rig.store()
        let visit = Visit()
        beams.keep(onPurchase: campfire)
        rig.switches.isMember = true
        rig.switches.memberChanges.send()
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(beams.beam(for: visit) == campfire)
        #expect(beams.taste == .member)
        #expect(rig.store().beam(for: visit) == campfire, "kept for good")
    }
}
