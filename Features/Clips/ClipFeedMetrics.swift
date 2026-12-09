import UIKit

struct ClipFeedMetrics: Equatable {
    static let maximumCardWidth: CGFloat = 960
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
    let sideInset: CGFloat
    let topInset: CGFloat

    init(bounds: CGSize, safeInsets: UIEdgeInsets = .zero, tablet: Bool) {
        let sideways = bounds.width > bounds.height && bounds.height < OrientationCoordinator.compactHeight
        if sideways {
            isCarousel = true
            isStage = true
            let safeWidth = max(0, bounds.width - safeInsets.left - safeInsets.right)
            let safeHeight = max(0, bounds.height - safeInsets.top - safeInsets.bottom)
            let width = min(safeWidth, safeHeight * 16 / 9)
            let height = width * 9 / 16
            cardSize = CGSize(width: width, height: height)
            spacing = 0
            sideInset = max(0, (bounds.width - width) / 2)
            topInset = max(0, safeInsets.top + (safeHeight - height) / 2)
            return
        }
        let carousel = bounds.width >= Self.minimumCarouselWidth && bounds.height > 0
            && (tablet || bounds.width > bounds.height)
        isCarousel = carousel
        isStage = false
        guard carousel else {
            cardSize = bounds
            spacing = 0
            sideInset = 0
            topInset = 0
            return
        }
        let clearance = bounds.height < 520 ? Self.sidewaysClearance : Self.verticalClearance
        var width = min(Self.maximumCardWidth, max(0, bounds.width - 2 * Self.minimumSideInset))
        let maximumCardHeight = max(0, bounds.height - clearance)
        width = min(width, maximumCardHeight * 16 / 9)
        cardSize = CGSize(width: width, height: width * 9 / 16)
        spacing = Self.cardSpacing
        sideInset = max(0, (bounds.width - width) / 2)
        topInset = max(0, (bounds.height - cardSize.height) / 2)
    }

    var step: CGFloat { cardSize.width + spacing }

    func offset(for index: Int) -> CGFloat {
        CGFloat(max(0, index)) * step
    }

    func index(for offset: CGFloat) -> Int {
        guard step > 0 else { return 0 }
        return Int((offset / step).rounded())
    }
}
