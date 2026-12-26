import UIKit
import EmbrCore

/// The Gestures page, set out as the Trackpad pane on a Mac: a moving picture of each gesture on top, then the picture's,
/// the chat's, the chat card's and the handle's gestures, each with its motion under its name, a switch or the action it runs, and a
/// tap on any row playing it in the picture.
extension SettingsViewController {
    func gestureSections() -> [SettingsSection] {
        let gestures = store.current.fullscreenGestures
        gestureDemo?.gestures = gestures
        var sections = [
            SettingsSection(id: "gestures.demo", items: [
                SettingsItem(id: "gestures.demo", title: String(localized: "Gestures"), kind: .custom { [weak self] in
                    let demo = GestureDemoView()
                    demo.gestures = self?.store.current.fullscreenGestures ?? .standard
                    self?.gestureDemo = demo
                    return demo
                }),
            ]),
            SettingsSection(
                id: "gestures.picture",
                header: String(localized: "Picture"),
                footer: String(localized: "On a past broadcast a double tap skips 10 seconds instead, and the picture keeps its one layout."),
                items: [
                    pictureActionItem(.pictureDoubleTap, String(localized: "Double-Tap"), symbol: "hand.tap.fill", chosen: gestures.pictureDoubleTap) { $0.pictureDoubleTap = $1 },
                    pictureActionItem(.pictureTwoFingerTap, String(localized: "Two-Finger Tap"), symbol: "hand.point.up.braille.fill", chosen: gestures.pictureTwoFingerTap) { $0.pictureTwoFingerTap = $1 },
                    gestureToggle(.pinchToZoom, String(localized: "Pinch to Zoom"), symbol: "hand.pinch.fill", color: .systemOrange, isOn: gestures.pinchToZoom) { $0.pinchToZoom = $1 },
                    gestureToggle(.swipeBetweenLayouts, String(localized: "Swipe Between Layouts"), symbol: "hand.draw.fill", color: .systemOrange, isOn: gestures.swipeBetweenLayouts) { $0.swipeBetweenLayouts = $1 },
                ]
            ),
            SettingsSection(
                id: "gestures.chat",
                header: String(localized: "Chat"),
                footer: String(localized: "One finger opens the keyboard, two open your emotes, in full screen and outside it. On the Overlay card two fingers move the card instead."),
                items: [
                    gestureToggle(.chatTwoFingerTap, String(localized: "Two-Finger Tap"), symbol: "face.smiling.inverse", color: .systemGreen, isOn: gestures.chatTwoFingerTap, keywords: emoteKeywords) { $0.chatTwoFingerTap = $1 },
                    gestureToggle(.chatTwoFingerPull, String(localized: "Two-Finger Pull"), symbol: "arrow.up.message.fill", color: .systemGreen, isOn: gestures.chatTwoFingerPull, keywords: emoteKeywords) { $0.chatTwoFingerPull = $1 },
                ]
            ),
            SettingsSection(
                id: "gestures.card",
                header: String(localized: "Overlay Chat"),
                footer: String(localized: "Throw the card off its own edge to hide chat, and swipe in from that edge to bring it back."),
                items: [
                    gestureToggle(.cardPinch, String(localized: "Pinch to Resize"), symbol: "arrow.left.and.right", color: .systemPurple, isOn: gestures.cardPinch) { $0.cardPinch = $1 },
                    gestureToggle(.cardMove, String(localized: "Move with Two Fingers"), symbol: "arrow.left.arrow.right", color: .systemPurple, isOn: gestures.cardMove) { $0.cardMove = $1 },
                    gestureMenu(
                        .cardTwoFingerTap, String(localized: "Two-Finger Tap"), symbol: "circle.lefthalf.filled", color: .systemPurple,
                        values: CardGestureAction.allCases, chosen: gestures.cardTwoFingerTap, title: \.title
                    ) { $0.cardTwoFingerTap = $1 },
                    gestureToggle(.edgeSwipe, String(localized: "Swipe In to Show Chat"), symbol: "arrow.left.to.line", color: .systemPurple, isOn: gestures.edgeSwipe) { $0.edgeSwipe = $1 },
                ]
            ),
            SettingsSection(
                id: "gestures.handle",
                header: String(localized: "Handle"),
                footer: String(localized: "The handle is the line on the chat card's inner edge, and the seam between the picture and chat in Beside and Below. Press and hold it for the Overlay options."),
                items: [
                    gestureMenu(
                        .handleDoubleTap, String(localized: "Double-Tap"), symbol: "hand.tap.fill", color: .systemBlue,
                        values: HandleGestureAction.allCases, chosen: gestures.handleDoubleTap, title: \.title
                    ) { $0.handleDoubleTap = $1 },
                    gestureToggle(.handleSnaps, String(localized: "Snap to Sizes"), symbol: "rectangle.2.swap", color: .systemBlue, isOn: gestures.handleSnaps) { $0.handleSnaps = $1 },
                    gestureToggle(.handleDragToHide, String(localized: "Pull Past the Edge to Hide"), symbol: "eye.slash.fill", color: .systemBlue, isOn: gestures.handleDragToHide) { $0.handleDragToHide = $1 },
                    gestureToggle(.handleOpacity, String(localized: "Drag Up or Down for Opacity"), symbol: "circle.lefthalf.filled", color: .systemBlue, isOn: gestures.handleOpacityDrag) { $0.handleOpacityDrag = $1 },
                ]
            ),
        ]
        sections.append(SettingsSection(id: "gestures.reset", items: [
            gestures == .standard
                ? SettingsItem(id: "gestures.none", title: String(localized: "Turn Off All Gestures"), kind: .action(role: .destructive) { [weak self] _, _ in
                    self?.setGestures { $0 = .none }
                })
                : SettingsItem(id: "gestures.standard", title: String(localized: "Restore Default Gestures"), kind: .action(role: .accent) { [weak self] _, _ in
                    self?.setGestures { $0 = .standard }
                }),
        ]))
        return sections
    }

    /// Saves a change to the gestures and hands the demo the new set at once, so a gesture it plays next acts on it.
    private func setGestures(_ change: (inout FullscreenGestures) -> Void) {
        var gestures = store.current.fullscreenGestures
        change(&gestures)
        let saved = gestures
        store.update { $0.gestures = saved == .standard ? nil : saved }
        gestureDemo?.gestures = saved
    }

    private var gestureKeywords: [String] {
        [String(localized: "Gestures"), String(localized: "Full Screen"), String(localized: "Trackpad")]
    }

    private var emoteKeywords: [String] {
        [String(localized: "Emotes"), String(localized: "Keyboard")]
    }

    private func gestureToggle(
        _ demo: GestureDemo,
        _ title: String,
        symbol: String,
        color: UIColor,
        isOn: Bool,
        keywords: [String] = [],
        set: @escaping (inout FullscreenGestures, Bool) -> Void
    ) -> SettingsItem {
        var item = SettingsItem(
            id: "gestures.\(demo.rawValue)",
            title: title,
            subtitle: demo.motion,
            icon: SettingsIcon(symbol: symbol, color: color),
            keywords: gestureKeywords + [demo.motion] + keywords,
            kind: .toggle(isOn: isOn) { [weak self] on in
                self?.setGestures { set(&$0, on) }
                self?.gestureDemo?.feature(demo)
            }
        )
        item.onSelect = { [weak self] in self?.gestureDemo?.feature(demo) }
        return item
    }

    private func pictureActionItem(
        _ demo: GestureDemo,
        _ title: String,
        symbol: String,
        chosen: PictureGestureAction,
        set: @escaping (inout FullscreenGestures, PictureGestureAction) -> Void
    ) -> SettingsItem {
        gestureMenu(demo, title, symbol: symbol, color: .systemOrange, values: PictureGestureAction.allCases, chosen: chosen, title: \.title, set: set)
    }

    private func gestureMenu<Value: Equatable>(
        _ demo: GestureDemo,
        _ title: String,
        symbol: String,
        color: UIColor,
        values: [Value],
        chosen: Value,
        title name: KeyPath<Value, String>,
        set: @escaping (inout FullscreenGestures, Value) -> Void
    ) -> SettingsItem {
        var item = SettingsItem(
            id: "gestures.\(demo.rawValue)",
            title: title,
            subtitle: demo.motion,
            icon: SettingsIcon(symbol: symbol, color: color),
            keywords: gestureKeywords + [demo.motion],
            kind: .menu(value: chosen[keyPath: name], choices: values.map { value in
                SettingsChoice(title: value[keyPath: name], isSelected: value == chosen) { [weak self] in
                    self?.setGestures { set(&$0, value) }
                    self?.gestureDemo?.feature(demo)
                }
            })
        )
        item.onSelect = { [weak self] in self?.gestureDemo?.feature(demo) }
        return item
    }
}
