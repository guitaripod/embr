import UIKit

struct ClipFeedMetrics: Equatable {
    static let maximumCardWidth: CGFloat = 1120
    static let minimumSideInset: CGFloat = 48
    static let cardSpacing: CGFloat = 20
    static let minimumCarouselWidth: CGFloat = 700
    static let verticalClearance: CGFloat = 160
    static let sidewaysClearance: CGFloat = 130

    let isCarousel: Bool
    /// A sideways phone window: the clip is the window, edge to edge, and the chrome floats over it.
    let isStage: Bool
    let cardSize: CGSize
    let spacing: CGFloat
    /// Where the focused card starts inside the window, measured from its leading edge, clear of the safe area.
    let leadingInset: CGFloat
    /// Where the focused card ends, short of the window's trailing edge, clear of the safe area.
    let trailingInset: CGFloat
    let topInset: CGFloat

    init(bounds: CGSize, safeInsets: UIEdgeInsets = .zero, tablet: Bool) {
        let safeWidth = max(0, bounds.width - safeInsets.left - safeInsets.right)
        let safeHeight = max(0, bounds.height - safeInsets.top - safeInsets.bottom)
        let sideways = bounds.width > bounds.height && bounds.height < OrientationCoordinator.compactHeight
        if sideways {
            isCarousel = true
            isStage = true
            let width = min(safeWidth, safeHeight * 16 / 9)
            let height = width * 9 / 16
            cardSize = CGSize(width: width, height: height)
            spacing = 0
            let side = max(0, (safeWidth - width) / 2)
            leadingInset = safeInsets.left + side
            trailingInset = safeInsets.right + side
            topInset = safeInsets.top + max(0, (safeHeight - height) / 2)
            return
        }
        let carousel = bounds.width >= Self.minimumCarouselWidth && bounds.height > 0
            && (tablet || bounds.width > bounds.height)
        isCarousel = carousel
        isStage = false
        guard carousel else {
            cardSize = bounds
            spacing = 0
            leadingInset = 0
            trailingInset = 0
            topInset = 0
            return
        }
        let clearance = bounds.height < 520 ? Self.sidewaysClearance : Self.verticalClearance
        var width = min(Self.maximumCardWidth, max(0, safeWidth - 2 * Self.minimumSideInset))
        let maximumCardHeight = max(0, safeHeight - clearance)
        width = min(width, maximumCardHeight * 16 / 9)
        cardSize = CGSize(width: width, height: width * 9 / 16)
        spacing = Self.cardSpacing
        let side = max(0, (safeWidth - width) / 2)
        leadingInset = safeInsets.left + side
        trailingInset = safeInsets.right + side
        topInset = safeInsets.top + max(0, (safeHeight - cardSize.height) / 2)
    }

    /// The focused card's centre within the safe area, which is where the carousel treats a card as focused.
    var safeCenterX: CGFloat {
        leadingInset + cardSize.width / 2
    }

    /// The pair of bottom-corner control clusters, keeping frequent controls under the thumbs in landscape.
    var usesHandDeck: Bool { isCarousel }

    var step: CGFloat { cardSize.width + spacing }

    func offset(for index: Int) -> CGFloat {
        CGFloat(max(0, index)) * step
    }

    func index(for offset: CGFloat) -> Int {
        guard step > 0 else { return 0 }
        return Int((offset / step).rounded())
    }
}
