import EmbrCore
import MidgarCore
import UIKit

extension ChatViewController {
    /// Draws this chat in a style of its own: its page behind the messages, its appearance on everything in the chat,
    /// and its colors, typeface and spacing on every message. Nil draws it as every other chat.
    func applyStyle(_ style: ChatStyle?) {
        loadViewIfNeeded()
        if style != nil, backdrop == nil {
            let page = ChatBackdropView(frame: view.bounds)
            page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            page.isHidden = standsOnPage
            view.insertSubview(page, at: 0)
            backdrop = page
        }
        backdrop?.show(style, over: standsOnPage || view.window == nil ? 0 : 0.35)
        view.overrideUserInterfaceStyle = style?.interfaceStyle ?? .unspecified
        let accent = style?.pageAccent(on: ChatStyle.Ink(Theme.background, traits: view.traitCollection))
        view.traitOverrides[RoomAccentTrait.self] = accent
        view.tintColor = accent?.uiColor
        viewModel.setStyle(style)
        updateBeam()
    }

    /// Leaves the page behind the messages to the screen this chat stands on, which then wears the chat's style from
    /// edge to edge, or draws it here again.
    func setStandsOnPage(_ stands: Bool) {
        loadViewIfNeeded()
        guard stands != standsOnPage else { return }
        standsOnPage = stands
        backdrop?.isHidden = stands
        guestBar.standsOnPage = stands
        composer.standsOnPage = stands
        view.backgroundColor = stands ? .clear : Theme.background
    }
}
