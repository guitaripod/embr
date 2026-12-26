import EmbrCore
import Foundation
@testable import MidgarOffersUI
import MidgarUI
import Testing
import UIKit

@testable import Embr

/// What a campaign does to Studio Pro's plans and to the sidebar's stage, and whom it leaves in peace.
@MainActor
struct StudioCampaignTests {
    private static let shelf = "com.guitaripod.embr.shelf.studio.winter"

    private final class World {
        var offer: MidgarPlanOffer?
    }

    private static func offer(insteadOf plan: String = StudioProStore.lifetimeID, price: Decimal = 40, regular: Decimal = 80) -> MidgarPlanOffer {
        MidgarPlanOffer(
            productID: shelf, insteadOf: plan, price: price, priceDisplay: "$\(price)", regular: regular, regularDisplay: "$\(regular)", detail: "Until January 6")
    }

    private func store(_ world: World) throws -> StudioProStore {
        let suite = "StudioCampaignTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return StudioProStore(defaults: defaults, week: .local(suite: suite), campaign: { world.offer })
    }

    @Test func theCampaignsProductStandsInForItsPlanAndNoOther() throws {
        let world = World()
        let store = try store(world)
        #expect(store.plans.map(\.productID) == StudioProStore.productIDs)
        #expect(store.plans.filter(\.isOffered).isEmpty)
        world.offer = Self.offer()
        #expect(store.plans.map(\.id) == StudioProStore.productIDs)
        let plan = store.plan(StudioProStore.lifetimeID)
        #expect(plan.productID == Self.shelf)
        #expect(plan.price == "$40")
        #expect(plan.regularPrice == "$80")
        #expect(plan.detail == "Until January 6")
        #expect(store.plans.filter(\.isOffered) == [plan])
        #expect(EmbrMidgar.shared.commerce.unlock(of: Self.shelf) == StudioProStore.entitlement)
    }

    #if DEBUG
    @Test func whoeverHasStudioProMeetsNoCampaign() throws {
        let world = World()
        world.offer = Self.offer()
        let store = try store(world)
        store.seedForScreenshots(subscriber: true)
        #expect(store.plans.filter(\.isOffered).isEmpty)
    }
    #endif

    @Test func theYearlySavingIsCountedFromThePricesInForce() throws {
        let world = World()
        let store = try store(world)
        world.offer = Self.offer(insteadOf: StudioProStore.yearlyID, price: 12, regular: 30)
        #expect(store.yearlySavingPercent == nil)
    }

    @Test func thePaywallOpensOnTheCampaignsPlanUntilThePersonPicks() throws {
        let world = World()
        world.offer = Self.offer()
        let paywall = StudioProViewController(pro: try store(world))
        paywall.loadViewIfNeeded()
        let plans = paywall.view.descendants(of: StudioPlanView.self)
        try #require(plans.count == 3)
        #expect(plans.map { $0.accessibilityTraits.contains(.selected) } == [false, false, true])
        let spoken = try #require(plans[2].accessibilityLabel)
        #expect(spoken.contains(Self.offer().spokenRegularPrice))
        #expect(spoken.contains("Until January 6"))
        let struck = plans[2].descendants(of: UILabel.self).compactMap(\.attributedText).filter { text in
            text.length > 0 && text.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) != nil
        }
        #expect(struck.map(\.string) == ["$80  " + String(localized: "\("$40") once", comment: "Paywall plan price")])
        let buttons = paywall.view.descendants(of: UIButton.self).compactMap { $0.configuration?.title }
        #expect(buttons.contains(MidgarPlanOffer.alreadyHaveIt))
        plans[0].sendActions(for: .touchUpInside)
        #expect(plans.map { $0.accessibilityTraits.contains(.selected) } == [true, false, false])
    }

    @Test func thePaywallGoesBackToTheRegularPriceWhenTheCampaignStops() async throws {
        let world = World()
        world.offer = Self.offer()
        let store = try store(world)
        let paywall = StudioProViewController(pro: store)
        paywall.loadViewIfNeeded()
        world.offer = nil
        store.changes.send()
        try await Task.sleep(for: .milliseconds(100))
        let plans = paywall.view.descendants(of: StudioPlanView.self)
        #expect(plans.map { $0.accessibilityTraits.contains(.selected) } == [true, false, false])
        #expect(plans[2].accessibilityLabel?.contains("$80") == false)
        let buttons = paywall.view.descendants(of: UIButton.self).compactMap { $0.configuration?.title }
        #expect(buttons.contains(String(localized: "Restore Purchases")))
    }

    /// Founding Member is a badge people paid for, so a campaign for Studio Pro never puts its price on that card.
    @Test func aStudioCampaignTakesTheStageUnderStudiosOwnName() throws {
        var facts = EmbrSidebarOutline.Facts(isMember: false)
        facts.campaign = .studioPro
        let content = EmbrSidebarOutline.content(facts)
        #expect(content.item(EmbrSidebarOutline.Identifier.member) == nil)
        guard case .premium(let stage) = try #require(content.item(EmbrSidebarOutline.Identifier.studioPro)).kind else {
            Issue.record("Studio Pro is not on a stage")
            return
        }
        #expect(stage.name == String(localized: "Studio Pro", comment: "Studio settings"))
        facts.campaign = .other
        #expect(EmbrSidebarOutline.content(facts).item(EmbrSidebarOutline.Identifier.member) != nil)
        #expect(EmbrSidebarOutline.content(facts).item(EmbrSidebarOutline.Identifier.studioPro) == nil)
    }
}
