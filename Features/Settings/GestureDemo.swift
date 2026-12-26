import UIKit
import EmbrCore

/// One gesture as the Gestures page shows it: the motion, the words for it, and what it does with the
/// viewer's own settings.
enum GestureDemo: String, CaseIterable {
    case pictureDoubleTap
    case pictureTwoFingerTap
    case pinchToZoom
    case swipeBetweenLayouts
    case chatTwoFingerTap
    case chatTwoFingerPull
    case cardPinch
    case cardMove
    case cardTwoFingerTap
    case edgeSwipe
    case handleDoubleTap
    case handleSnaps
    case handleDragToHide
    case handleOpacity
    case handleHold

    /// What the finger does, as the row under the demo and the row's subtitle say it.
    var motion: String {
        switch self {
        case .pictureDoubleTap: String(localized: "Double-tap the picture")
        case .pictureTwoFingerTap: String(localized: "Tap the picture with two fingers")
        case .pinchToZoom: String(localized: "Spread or pinch two fingers on the picture")
        case .swipeBetweenLayouts: String(localized: "Swipe left or right with two fingers")
        case .cardPinch: String(localized: "Pinch the chat card with two fingers")
        case .cardMove: String(localized: "Drag the chat card with two fingers")
        case .cardTwoFingerTap: String(localized: "Tap the chat card with two fingers")
        case .edgeSwipe: String(localized: "Swipe in from the edge of the screen")
        case .handleDoubleTap: String(localized: "Double-tap the handle")
        case .handleSnaps: String(localized: "Drag the handle sideways")
        case .handleDragToHide: String(localized: "Drag the handle past its smallest size")
        case .handleOpacity: String(localized: "Drag the handle up or down")
        case .handleHold: String(localized: "Press and hold the handle")
        case .chatTwoFingerTap: String(localized: "Tap the chat with two fingers")
        case .chatTwoFingerPull: String(localized: "Pull the chat up with two fingers")
        }
    }

    /// What the gesture does with the viewer's settings, or Off.
    func effect(_ gestures: FullscreenGestures) -> String {
        switch self {
        case .pictureDoubleTap: Self.effect(of: gestures.pictureDoubleTap)
        case .pictureTwoFingerTap: Self.effect(of: gestures.pictureTwoFingerTap)
        case .pinchToZoom:
            gestures.pinchToZoom ? String(localized: "Fills the screen with the picture, or fits it again") : Self.offText
        case .swipeBetweenLayouts:
            gestures.swipeBetweenLayouts ? String(localized: "Steps through the chat layouts") : Self.offText
        case .cardPinch:
            gestures.cardPinch ? String(localized: "Makes the chat card wider or narrower") : Self.offText
        case .cardMove:
            gestures.cardMove ? String(localized: "Carries the card to the other side, or off the edge to hide it") : Self.offText
        case .cardTwoFingerTap:
            switch gestures.cardTwoFingerTap {
            case .cycleOpacity: String(localized: "Changes how see-through the card is")
            case .hideChat: String(localized: "Hides chat")
            case .off: Self.offText
            }
        case .edgeSwipe:
            gestures.edgeSwipe ? String(localized: "Brings hidden chat back") : Self.offText
        case .handleDoubleTap:
            switch gestures.handleDoubleTap {
            case .resetSize: String(localized: "Puts chat back to its standard size")
            case .hideChat: String(localized: "Hides chat")
            case .off: Self.offText
            }
        case .handleSnaps:
            gestures.handleSnaps ? String(localized: "Catches Narrow, Standard and Wide on the way") : String(localized: "Moves freely")
        case .handleDragToHide:
            gestures.handleDragToHide ? String(localized: "Hides chat when you let go") : Self.offText
        case .handleOpacity:
            gestures.handleOpacityDrag ? String(localized: "Changes the overlay's opacity in 10% steps") : Self.offText
        case .handleHold:
            String(localized: "Opens the Overlay options")
        case .chatTwoFingerTap, .chatTwoFingerPull:
            isOn(gestures) ? String(localized: "Opens the emote keyboard") : Self.offText
        }
    }

    func isOn(_ gestures: FullscreenGestures) -> Bool {
        switch self {
        case .pictureDoubleTap: gestures.pictureDoubleTap != .off
        case .pictureTwoFingerTap: gestures.pictureTwoFingerTap != .off
        case .pinchToZoom: gestures.pinchToZoom
        case .swipeBetweenLayouts: gestures.swipeBetweenLayouts
        case .cardPinch: gestures.cardPinch
        case .cardMove: gestures.cardMove
        case .cardTwoFingerTap: gestures.cardTwoFingerTap != .off
        case .edgeSwipe: gestures.edgeSwipe
        case .handleDoubleTap: gestures.handleDoubleTap != .off
        case .handleSnaps: true
        case .handleDragToHide: gestures.handleDragToHide
        case .handleOpacity: gestures.handleOpacityDrag
        case .handleHold: true
        case .chatTwoFingerTap: gestures.chatTwoFingerTap
        case .chatTwoFingerPull: gestures.chatTwoFingerPull
        }
    }

    static func effect(of action: PictureGestureAction) -> String {
        switch action {
        case .toggleChat: String(localized: "Shows or hides chat")
        case .nextLayout: String(localized: "Switches to the next chat layout")
        case .zoom: String(localized: "Fills the screen with the picture, or fits it again")
        case .mute: String(localized: "Mutes or unmutes the stream")
        case .off: offText
        }
    }

    static var offText: String { String(localized: "Off") }
}

extension PictureGestureAction {
    var title: String {
        switch self {
        case .toggleChat: String(localized: "Show or Hide Chat")
        case .nextLayout: String(localized: "Next Layout")
        case .zoom: String(localized: "Zoom to Fill")
        case .mute: String(localized: "Mute")
        case .off: String(localized: "Off")
        }
    }
}

extension CardGestureAction {
    var title: String {
        switch self {
        case .cycleOpacity: String(localized: "Change Opacity")
        case .hideChat: String(localized: "Hide Chat")
        case .off: String(localized: "Off")
        }
    }
}

extension HandleGestureAction {
    var title: String {
        switch self {
        case .resetSize: String(localized: "Reset Size")
        case .hideChat: String(localized: "Hide Chat")
        case .off: String(localized: "Off")
        }
    }
}
