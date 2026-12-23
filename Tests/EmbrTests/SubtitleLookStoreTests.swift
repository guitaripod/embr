import Combine
import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

@MainActor
private final class Membership {
    var isMember = false
    let changes = PassthroughSubject<Void, Never>()
}

@MainActor
private struct Rig {
    let suite = "SubtitleLookStoreTests-\(UUID().uuidString)"
    let membership = Membership()
    let now = ISO8601DateFormatter().date(from: "2026-12-22T12:00:00Z")!

    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    func store() -> SubtitleLookStore {
        let membership = membership, now = now
        return SubtitleLookStore(
            defaults: defaults, days: .local("subtitles", suite: suite), isMember: { membership.isMember },
            memberChanges: membership.changes.eraseToAnyPublisher(), now: { now }
        )
    }

    func clean() { defaults.removePersistentDomain(forName: suite) }
}

private final class Player {}

private let film = SubtitleLook.template(id: "film")!
private let comic = SubtitleLook.template(id: "comic")!

@MainActor
@Suite struct SubtitleLookStoreTests {
    @Test func onlyAMemberKeepsALookButTheSheetRemembersTheLastTried() {
        let rig = Rig()
        defer { rig.clean() }
        let looks = rig.store(), player = Player()
        looks.save(film)
        #expect(looks.look(for: player) == .standard)
        #expect(looks.startingLook == film)
        #expect(rig.store().startingLook == film, "kept across launches")

        rig.membership.isMember = true
        looks.save(comic)
        #expect(looks.look(for: player) == comic)
        #expect(rig.store().look(for: player) == comic, "a member's look is kept across launches")
    }

    @Test func aLookBeingTriedOnIsShownEverywhereUntilItsSheetCloses() {
        let rig = Rig()
        defer { rig.clean() }
        let looks = rig.store(), player = Player()
        looks.tryOn(film)
        #expect(looks.look(for: player) == film)
        #expect(looks.look(for: nil) == film)
        looks.tryOn(nil)
        #expect(looks.look(for: player) == .standard)
        #expect(looks.taste == .available, "trying on spends nothing")
    }

    @Test func todaysLookGoesWithTheStreamItIsWornOn() {
        let rig = Rig()
        defer { rig.clean() }
        let looks = rig.store(), other = Player()
        #expect(!looks.wear(.standard, on: other), "the standard look is no taste")
        do {
            let player = Player()
            #expect(looks.wear(film, on: player))
            #expect(looks.taste == .wearing(film))
            #expect(looks.look(for: player) == film)
            #expect(looks.look(for: other) == .standard, "worn on this stream only")
            #expect(!looks.wear(comic, on: player))
        }
        #expect(looks.taste == .spent)
        #expect(rig.store().taste == .spent, "the day stays spent across launches")
    }

    @Test func aLookPickedInSettingsGoesOnTheNextStreamWithSubtitles() {
        let rig = Rig()
        defer { rig.clean() }
        let looks = rig.store(), player = Player()
        #expect(looks.wear(comic, on: nil))
        #expect(looks.taste == .ready(comic))
        #expect(rig.store().taste == .available, "nothing is spent until it is worn")
        looks.visitBegan(player)
        #expect(looks.look(for: player) == comic)
        #expect(looks.taste == .wearing(comic))
    }

    @Test func aPurchaseKeepsTheLookItWasFor() async {
        let rig = Rig()
        defer { rig.clean() }
        let looks = rig.store(), player = Player()
        looks.keep(onPurchase: film)
        rig.membership.isMember = true
        rig.membership.changes.send()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(looks.look(for: player) == film)
        #expect(looks.taste == .member)
        #expect(rig.store().look(for: player) == film, "kept for good")
    }
}

@MainActor
@Suite struct SubtitleStyleTests {
    @Test func theStandardLookIsTheOneIOSGivesEveryCaption() {
        #expect(SubtitleStyle.dressed(in: .standard) == .system())
        #expect(SubtitleStyle.dressed(in: SubtitleLook.standard.changed { $0.mark = .heart }) == .system())
        #expect(SubtitleStyle.dressed(in: film) != .system())
    }

    @Test func theStyleTheViewerPickedInIOSCountsPartByPart() {
        let standard = CaptionAppearance()
        #expect(SubtitleStyle(standard, asIOSCame: standard) == SubtitleStyle(), "as iOS came, subtitles look as Embr draws them")

        var classic = standard
        classic.card = .black
        classic.rounding = 0
        classic.face = UIFont.monospacedSystemFont(ofSize: 17, weight: .regular).fontDescriptor
        let typed = SubtitleStyle(classic, asIOSCame: standard)
        #expect(typed.back == .black && typed.corner == 0 && typed.size == 1)
        #expect(typed.font(of: 17).familyName == UIFont.monospacedSystemFont(ofSize: 17, weight: .regular).familyName)

        var outline = standard
        outline.card = UIColor.black.withAlphaComponent(0)
        outline.size = 1.5
        outline.edge = .outline
        outline.face = UIFont.systemFont(ofSize: 17).fontDescriptor
        let drawn = SubtitleStyle(outline, asIOSCame: standard)
        #expect(drawn.back.cgColor.alpha == 0 && drawn.edge == .outline && drawn.size == 1.5)
        #expect(drawn.face == nil, "iOS's own typeface stays at the weight that reads best over a picture")
    }

    @Test func everyPresetIsDrawnAndASpeechBubbleHasRoomForItsTail() {
        let blocks = [SubtitleStage.Block(line: 0, rows: ["No way. Did you see that?"], said: 0.5)]
        for look in SubtitleLook.templates {
            let painter = SubtitlePainter(blocks: blocks, style: .dressed(in: look), points: 16)
            let size = painter.size
            #expect(size.width > 60 && size.height > 16, "\(look.title)")
            let picture = UIGraphicsImageRenderer(size: size).image { _ in painter.draw(in: CGRect(origin: .zero, size: size)) }
            #expect(picture.pngData().map { $0.count > 400 } == true, "\(look.title) draws nothing")
        }
        let plain = SubtitlePainter(blocks: blocks, style: .dressed(in: comic.changed { $0.backing = .card }), points: 16)
        #expect(SubtitlePainter(blocks: blocks, style: .dressed(in: comic), points: 16).size.height > plain.size.height)
    }

    @Test func aPageShownWholeIsTheSameHoweverMuchOfItWasSaid() {
        let page = { (said: Double) in [SubtitleStage.Block(line: 0, rows: ["one two three"], said: said)] }
        let whole = SubtitleStyle.dressed(in: film), words = SubtitleStyle.dressed(in: SubtitleLook.template(id: "karaoke")!)
        #expect(SubtitlePainter(blocks: page(0.1), style: whole, points: 16) == SubtitlePainter(blocks: page(0.8), style: whole, points: 16))
        #expect(SubtitlePainter(blocks: page(0.05), style: words, points: 16) == SubtitlePainter(blocks: page(0.2), style: words, points: 16), "the same word is being said")
        #expect(SubtitlePainter(blocks: page(0.1), style: words, points: 16) != SubtitlePainter(blocks: page(0.8), style: words, points: 16))
    }
}

@MainActor
@Suite struct SubtitleSettingsTests {
    private func page() -> (settings: SettingsViewController, store: SettingsStore) {
        let name = "SubtitleSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let store = SettingsStore(defaults: defaults)
        return (SettingsViewController(store: store), store)
    }

    private func item(_ id: String, on settings: SettingsViewController) -> SettingsItem? {
        settings.subtitleSections().flatMap(\.items).first { $0.id == id }
    }

    private func choices(_ item: SettingsItem?) -> [SettingsChoice] {
        guard case .menu(_, let choices) = item?.kind else { return [] }
        return choices
    }

    private func set(_ item: SettingsItem?, _ on: Bool) {
        guard case .toggle(_, let set) = item?.kind else { return }
        set(on)
    }

    @Test func bothChoicesAreOffUntilTheViewerPicks() throws {
        let (settings, store) = page()
        #expect(choices(item("subtitles.own", on: settings)).first { $0.isSelected }?.title == SubtitleCopy.off)
        let spoken = try #require(choices(item("subtitles.own", on: settings)).first { $0.title == SubtitleCopy.asSpoken })
        spoken.select()
        #expect(store.current.subtitlePreferences.own == "spoken")
        #expect(store.current.subtitlePreferences.foreign == nil)

        let foreign = choices(item("subtitles.foreign", on: settings))
        #expect(foreign.count >= 3)
        foreign[1].select()
        let stored = try #require(store.current.subtitlePreferences.foreign)
        guard case .translated = SubtitleChoice(stored: stored) else { return #expect(Bool(false), "the viewer's own language comes first") }
        #expect(choices(item("subtitles.foreign", on: settings))[1].isSelected)
    }

    @Test func aLanguageChosenOnAStreamIsInTheMenuHoweverItIsWritten() {
        let (settings, store) = page()
        store.update { $0.subtitles = SubtitlePreferences(foreign: "to:sv") }
        #expect(choices(item("subtitles.foreign", on: settings)).first { $0.isSelected }?.title == SubtitleCopy.targetName(of: Locale.Language(identifier: "sv")))
        settings.subtitleTargets = ["en", "sv", "de"].map(Locale.Language.init(identifier:))
        let selected = choices(item("subtitles.foreign", on: settings)).filter(\.isSelected)
        #expect(selected.count == 1)
    }

    @Test func switchesStoreOnlyWhatDiffersFromTheStandard() {
        let (settings, store) = page()
        set(item("subtitles.slurs", on: settings), false)
        set(item("subtitles.mobileData", on: settings), true)
        #expect(!store.current.subtitlePreferences.hidesSlurs)
        #expect(store.current.subtitlePreferences.usesMobileData)
        set(item("subtitles.slurs", on: settings), true)
        set(item("subtitles.mobileData", on: settings), false)
        #expect(store.current.subtitlePreferences == .standard)

        #expect(item("subtitles.buzz", on: settings) != nil)
        set(item("subtitles.ticks", on: settings), false)
        #expect(item("subtitles.buzz", on: settings) == nil, "no buzz without marks")
        #expect(!store.current.subtitlePreferences.marksAnswers)
    }
}
