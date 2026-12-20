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
    let suite = "ChatStyleStoreTests-\(UUID().uuidString)"
    let membership = Membership()
    var now = ISO8601DateFormatter().date(from: "2026-12-20T12:00:00Z")!

    var defaults: UserDefaults {
        UserDefaults(suiteName: suite)!
    }

    func store() -> ChatStyleStore {
        let membership = membership
        let now = now
        return ChatStyleStore(
            defaults: defaults,
            days: .local("chatstyle", suite: suite),
            isMember: { membership.isMember },
            memberChanges: membership.changes.eraseToAnyPublisher(),
            now: { now }
        )
    }

    func clean() {
        defaults.removePersistentDomain(forName: suite)
    }
}

private let sweet = ChatStyle.plain.wearing(ChatStyle.template(id: "strawberry-milk")!)
private let bold = ChatStyle.plain.wearing(ChatStyle.template(id: "neon-grid")!)

@MainActor
@Suite struct ChatStyleStoreTests {
    @Test func everyoneKeepsTextSizeAndSpacingButOnlyMembersKeepLooks() {
        let rig = Rig()
        defer { rig.clean() }
        let styles = rig.store()
        var style = sweet
        style.textScale = 1.3
        style.density = .compact
        styles.save(style, for: "1")
        #expect(styles.style(for: "1") == style.freeParts)
        #expect(styles.startingStyle(for: "1") == style, "the sheet opens on the look last tried")
        #expect(rig.store().style(for: "1") == style.freeParts, "kept across launches")

        rig.membership.isMember = true
        styles.save(style, for: "2")
        #expect(styles.style(for: "2") == style)
        #expect(rig.store().style(for: "2") == style)
        rig.membership.isMember = false
        #expect(styles.style(for: "2") == style.freeParts, "a refunded member's looks fold back, their text size stays")
    }

    @Test func aTryOnShowsUntilTheSheetLetsGo() {
        let rig = Rig()
        defer { rig.clean() }
        let styles = rig.store()
        var told: [String?] = []
        let watch = styles.changes.sink { told.append($0) }
        styles.tryOn(bold, for: "1")
        #expect(styles.style(for: "1") == bold)
        #expect(styles.style(for: "2") == nil)
        styles.tryOn(nil, for: "1")
        #expect(styles.style(for: "1") == nil)
        #expect(told == ["1", "1"])
        watch.cancel()
    }

    @Test func oneChatWearsALookForOneVisitADay() {
        let rig = Rig()
        defer { rig.clean() }
        let styles = rig.store()
        var textOnly = ChatStyle.plain
        textOnly.textScale = 1.5
        styles.save(textOnly, for: "1")
        #expect(styles.taste == .available)
        #expect(!styles.wear(.plain, on: "1"), "a plain style is no look to wear")
        #expect(styles.wear(sweet, on: "1"))
        #expect(styles.taste == .wearing(channelID: "1", style: sweet))
        #expect(styles.style(for: "1")?.template == "strawberry-milk")
        #expect(styles.style(for: "1")?.textScale == 1.5, "the worn look keeps the chat's own text size")
        #expect(styles.wornTemplate(in: "1") == sweet)
        #expect(styles.wornTemplate(in: "2") == nil)
        #expect(!styles.wear(bold, on: "2"), "one chat at a time")

        styles.endVisit(closing: "2")
        #expect(styles.taste == .wearing(channelID: "1", style: sweet), "closing another chat leaves it on")
        styles.endVisit()
        #expect(styles.style(for: "1") == textOnly)
        #expect(styles.taste == .spent)
        #expect(rig.store().taste == .spent, "the day is kept")

        var tomorrow = rig
        tomorrow.now = rig.now.addingTimeInterval(86_400)
        #expect(tomorrow.store().taste == .available)
    }

    @Test func aPurchaseKeepsTheLookItWasFor() async throws {
        let rig = Rig()
        defer { rig.clean() }
        let styles = rig.store()
        styles.keep(bold, onPurchaseFor: "7")
        #expect(styles.style(for: "7") == nil)
        rig.membership.isMember = true
        var told: [String?] = []
        let watch = styles.changes.sink { told.append($0) }
        rig.membership.changes.send()
        try await Task.sleep(for: .milliseconds(100))
        #expect(styles.style(for: "7") == bold)
        #expect(told.contains(nil))
        #expect(rig.store().style(for: "7") == bold, "kept across launches, as after an Ask to Buy approval")
        watch.cancel()
    }

    @Test func aMemberHasNoTasteAndPosingWritesNothing() {
        let rig = Rig()
        defer { rig.clean() }
        rig.membership.isMember = true
        let styles = rig.store()
        #expect(styles.taste == .member)
        #expect(!styles.wear(sweet, on: "1"))
        styles.poseForScreenshots(["1": sweet])
        styles.save(bold, for: "2")
        #expect(styles.style(for: "1") == sweet)
        #expect(rig.store().style(for: "2") == nil)
    }

    @Test func aStyleDrawsWithItsOwnColorsAndSpacing() throws {
        let settings = Settings.default
        let message = ChatMessage(
            id: "m",
            channelID: "c",
            timestamp: Date(),
            author: ChatUser(id: "u", login: "mika", displayName: "mika", color: ChatColor(red: 255, green: 255, blue: 0)),
            fragments: [.text("hi")]
        )
        let plain = MessageLayout(width: 320, settings: settings, catalog: EmoteCatalog(), badges: BadgeCatalog()).layout(message)
        var roomy = sweet
        roomy.density = .roomy
        let styled = MessageLayout(width: 320, settings: settings, catalog: EmoteCatalog(), badges: BadgeCatalog(), style: roomy).layout(message)
        #expect(plain.bubble == nil)
        #expect(styled.bubble != nil)
        #expect(styled.rowInset > plain.rowInset)
        #expect(styled.attributedText.string == "mika ♡ hi")
        let nameColor = styled.attributedText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        let page = try #require(roomy.middle)
        #expect(ChatStyle.Ink(try #require(nameColor)).contrast(with: page) >= ChatStyle.nameContrast - 0.05)
        let font = styled.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        #expect(font?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
    }
}
