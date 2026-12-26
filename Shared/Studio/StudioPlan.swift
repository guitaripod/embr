import Foundation

/// One of Studio Pro's plans as a paywall draws it: what a press buys, what it costs now and, while a campaign lowers it,
/// what it costs without one.
struct StudioPlan: Equatable {
    /// The plan's own product, which names it whatever a press buys.
    let id: String
    /// The product a press buys: the plan's own, or the campaign's in its place.
    let productID: String
    /// Nil until the App Store has said.
    let price: String?
    /// The regular price a campaign's stands beside, struck through.
    var regularPrice: String?
    /// `Regular price $29.99`, for VoiceOver, which can't hear a line through a price.
    var spokenRegularPrice: String?
    /// What the campaign saves, such as `SAVE 40%`.
    var badge: String?
    /// The campaign's own line, such as its last day.
    var detail: String?

    var isOffered: Bool { productID != id }
}
