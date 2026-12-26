import Foundation

/// What a tap on a full-screen stream's picture does.
public nonisolated enum PictureGestureAction: String, Codable, CaseIterable, Sendable {
    case toggleChat
    case nextLayout
    case zoom
    case mute
    case off
}

/// What a two-finger tap on the Overlay chat card does.
public nonisolated enum CardGestureAction: String, Codable, CaseIterable, Sendable {
    case cycleOpacity
    case hideChat
    case off
}

/// What a double tap on a chat handle (the Overlay card's edge, the seam above the band, the seam beside the column)
/// does.
public nonisolated enum HandleGestureAction: String, Codable, CaseIterable, Sendable {
    case resetSize
    case hideChat
    case off
}

/// The full-screen gestures, set as a trackpad's are: each one on or off, and the taps given the action they run. The two
/// on the chat itself, which open the emotes, work outside full screen too.
public nonisolated struct FullscreenGestures: Codable, Sendable, Equatable {
    public var pictureDoubleTap: PictureGestureAction
    public var pictureTwoFingerTap: PictureGestureAction
    public var pinchToZoom: Bool
    public var swipeBetweenLayouts: Bool
    public var cardPinch: Bool
    public var cardMove: Bool
    public var cardTwoFingerTap: CardGestureAction
    public var edgeSwipe: Bool
    public var handleDoubleTap: HandleGestureAction
    public var handleSnaps: Bool
    public var handleDragToHide: Bool
    public var handleOpacityDrag: Bool
    public var chatTwoFingerTap: Bool
    public var chatTwoFingerPull: Bool

    public init(
        pictureDoubleTap: PictureGestureAction = .toggleChat,
        pictureTwoFingerTap: PictureGestureAction = .mute,
        pinchToZoom: Bool = true,
        swipeBetweenLayouts: Bool = true,
        cardPinch: Bool = true,
        cardMove: Bool = true,
        cardTwoFingerTap: CardGestureAction = .cycleOpacity,
        edgeSwipe: Bool = true,
        handleDoubleTap: HandleGestureAction = .resetSize,
        handleSnaps: Bool = true,
        handleDragToHide: Bool = true,
        handleOpacityDrag: Bool = true,
        chatTwoFingerTap: Bool = true,
        chatTwoFingerPull: Bool = true
    ) {
        self.pictureDoubleTap = pictureDoubleTap
        self.pictureTwoFingerTap = pictureTwoFingerTap
        self.pinchToZoom = pinchToZoom
        self.swipeBetweenLayouts = swipeBetweenLayouts
        self.cardPinch = cardPinch
        self.cardMove = cardMove
        self.cardTwoFingerTap = cardTwoFingerTap
        self.edgeSwipe = edgeSwipe
        self.handleDoubleTap = handleDoubleTap
        self.handleSnaps = handleSnaps
        self.handleDragToHide = handleDragToHide
        self.handleOpacityDrag = handleOpacityDrag
        self.chatTwoFingerTap = chatTwoFingerTap
        self.chatTwoFingerPull = chatTwoFingerPull
    }

    private enum CodingKeys: String, CodingKey {
        case pictureDoubleTap, pictureTwoFingerTap, pinchToZoom, swipeBetweenLayouts, cardPinch, cardMove
        case cardTwoFingerTap, edgeSwipe, handleDoubleTap, handleSnaps, handleDragToHide, handleOpacityDrag
        case chatTwoFingerTap, chatTwoFingerPull
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = FullscreenGestures()
        pictureDoubleTap = Self.decode(container, .pictureDoubleTap) ?? fallback.pictureDoubleTap
        pictureTwoFingerTap = Self.decode(container, .pictureTwoFingerTap) ?? fallback.pictureTwoFingerTap
        pinchToZoom = Self.decode(container, .pinchToZoom) ?? fallback.pinchToZoom
        swipeBetweenLayouts = Self.decode(container, .swipeBetweenLayouts) ?? fallback.swipeBetweenLayouts
        cardPinch = Self.decode(container, .cardPinch) ?? fallback.cardPinch
        cardMove = Self.decode(container, .cardMove) ?? fallback.cardMove
        cardTwoFingerTap = Self.decode(container, .cardTwoFingerTap) ?? fallback.cardTwoFingerTap
        edgeSwipe = Self.decode(container, .edgeSwipe) ?? fallback.edgeSwipe
        handleDoubleTap = Self.decode(container, .handleDoubleTap) ?? fallback.handleDoubleTap
        handleSnaps = Self.decode(container, .handleSnaps) ?? fallback.handleSnaps
        handleDragToHide = Self.decode(container, .handleDragToHide) ?? fallback.handleDragToHide
        handleOpacityDrag = Self.decode(container, .handleOpacityDrag) ?? fallback.handleOpacityDrag
        chatTwoFingerTap = Self.decode(container, .chatTwoFingerTap) ?? fallback.chatTwoFingerTap
        chatTwoFingerPull = Self.decode(container, .chatTwoFingerPull) ?? fallback.chatTwoFingerPull
    }

    public static let standard = FullscreenGestures()

    /// Every gesture off and every tap doing nothing, which the page offers as a way back to buttons alone.
    public static let none = FullscreenGestures(
        pictureDoubleTap: .off,
        pictureTwoFingerTap: .off,
        pinchToZoom: false,
        swipeBetweenLayouts: false,
        cardPinch: false,
        cardMove: false,
        cardTwoFingerTap: .off,
        edgeSwipe: false,
        handleDoubleTap: .off,
        handleSnaps: false,
        handleDragToHide: false,
        handleOpacityDrag: false,
        chatTwoFingerTap: false,
        chatTwoFingerPull: false
    )

    /// How many of the fourteen gestures are on, for the row that opens the page.
    public var enabledCount: Int {
        [
            pictureDoubleTap != .off, pictureTwoFingerTap != .off, pinchToZoom, swipeBetweenLayouts,
            cardPinch, cardMove, cardTwoFingerTap != .off, edgeSwipe,
            handleDoubleTap != .off, handleSnaps, handleDragToHide, handleOpacityDrag,
            chatTwoFingerTap, chatTwoFingerPull
        ].filter { $0 }.count
    }

    public static let gestureCount = 14

    /// A value written by a newer or older build that this one cannot read is dropped rather than failing the whole
    /// settings file.
    private static func decode<Value: Decodable>(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Value? {
        (try? container.decodeIfPresent(Value.self, forKey: key)) ?? nil
    }
}

/// The arithmetic behind the full-screen gestures, kept apart from the views so it can be proved.
public nonisolated enum FullscreenGestureMath {
    /// How close, in points, a dragged width must come to a preset width to settle on it.
    public static let snapRadius: Double = 14

    /// The width a drag or pinch proposes, settled on the nearest preset within `snapRadius`; nil `snapped` means it
    /// stays where the finger put it.
    public static func snap(_ proposed: Double, to detents: [Double], enabled: Bool) -> (width: Double, snapped: Int?) {
        guard enabled else { return (proposed, nil) }
        var best: (index: Int, distance: Double)?
        for (index, detent) in detents.enumerated() {
            let distance = abs(detent - proposed)
            guard distance <= snapRadius else { continue }
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        guard let best else { return (proposed, nil) }
        return (detents[best.index], best.index)
    }

    /// Where a flung thing comes to rest, as UIKit's scroll views decelerate: `velocity` in points a second.
    public static func projected(_ position: Double, velocity: Double, decelerationRate: Double = 0.998) -> Double {
        position + velocity / 1000 * decelerationRate / (1 - decelerationRate)
    }

    /// Which side of the window a card let go of ends on: the half its flung centre lands in.
    public static func endsOnLeadingSide(centerX: Double, velocityX: Double, containerWidth: Double) -> Bool {
        projected(centerX, velocity: velocityX) < containerWidth / 2
    }

    /// Whether a card let go of is thrown off its own edge of the window: more than half of it past the edge once the
    /// fling is spent.
    public static func throwsOffEdge(
        cardMinX: Double,
        cardWidth: Double,
        velocityX: Double,
        containerWidth: Double,
        leading: Bool
    ) -> Bool {
        let landing = projected(cardMinX, velocity: velocityX)
        return leading ? landing + cardWidth / 2 < 0 : landing + cardWidth / 2 > containerWidth
    }

    /// How far past its smallest size a handle has to be pulled, in points, for letting go to hide the chat.
    public static let hideOvershoot: Double = 56

    /// Whether letting go of a handle hides the chat: pulled `hideOvershoot` past the smallest size, or flung that way
    /// hard from within half of it.
    public static func dragHides(overshoot: Double, velocityTowardEdge: Double, enabled: Bool) -> Bool {
        guard enabled, overshoot > 0 else { return false }
        if overshoot >= hideOvershoot { return true }
        return overshoot >= hideOvershoot / 2 && velocityTowardEdge > 900
    }

    /// How far a pulled handle shows past its smallest size: the finger's overshoot, damped as a rubber band is.
    public static func rubberBand(_ overshoot: Double, limit: Double = 120) -> Double {
        guard overshoot > 0 else { return 0 }
        return limit * (1 - 1 / (overshoot * 0.55 / limit + 1))
    }

    /// The zoom a pinch on the picture leaves: out past 8 % fills the window, in past 8 % fits it again, anything less
    /// keeps what was there.
    public static func zoom(afterPinchScale scale: Double, wasZoomed: Bool) -> Bool {
        if scale >= 1.08 { return true }
        if scale <= 0.92 { return false }
        return wasZoomed
    }

    /// How far, in points, a finger travels up or down the handle for each 10 % of overlay opacity.
    public static let opacityStepDistance: Double = 26

    /// The overlay opacity an up-and-down drag on the handle leaves, in 10 % steps from where it began: `dragUp` is
    /// how far the finger has gone up, in points. A start between steps (75 %) moves to the next step in the
    /// direction of the drag, and the result never leaves 0 to 100 %.
    public static func opacity(from start: Double, dragUp: Double) -> Double {
        let steps = Int((dragUp / opacityStepDistance).rounded(.towardZero))
        guard steps != 0 else { return start }
        let tenths = start * 10
        let base = steps > 0 ? (tenths + 1e-6).rounded(.down) : (tenths - 1e-6).rounded(.up)
        return min(10, max(0, base + Double(steps))) / 10
    }

    /// Which way a two-finger swipe across the picture steps the layouts: nil when it was too short, too slow or
    /// more up and down than across.
    public static func layoutStep(translationX: Double, translationY: Double, velocityX: Double) -> Int? {
        guard abs(translationX) > abs(translationY) * 1.4 else { return nil }
        guard abs(translationX) >= 70 || (abs(translationX) >= 28 && abs(velocityX) > 500) else { return nil }
        return translationX < 0 ? 1 : -1
    }
}
