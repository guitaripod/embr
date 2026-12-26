import MidgarCommerce
import MidgarCore
import MidgarOffers
import MidgarOffersUI
import UIKit

/// Lets a campaign's ribbon land at the top of a room's list. It stays away while a stream plays on in the floating bar,
/// in a session that has had an ask of Embr's own, and from a viewer whose campaign is for Studio Pro and who has never
/// streamed with Studio.
@MainActor
enum CampaignRibbon {
    static func attach(to room: UIViewController) {
        MidgarOfferRibbon.attach(to: room) {
            isGoodMoment
        } openPlans: { [weak room] _ in
            guard let room else { return }
            MidgarPaywallMoments.noteShown(placement: .ribbon)
            room.present(StudioProViewController.sheet(), animated: true)
        }
    }

    private static var isGoodMoment: Bool {
        guard MidgarOffers.isRehearsing || !EmbrPhoneSidebar.isStaged else { return false }
        return StudioProStore.shared.welcomes(MidgarOffers.shared?.offer(at: .ribbon))
            && PlaybackSession.shared.channel == nil && !WatchOffer.shared.hasSpoken
    }
}
