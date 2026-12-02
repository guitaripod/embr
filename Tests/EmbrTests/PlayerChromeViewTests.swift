import Testing
import UIKit

@testable import Embr

@MainActor
@Suite struct PlayerChromeViewTests {
    private func laidOutChrome(width: CGFloat = 390) -> PlayerChromeView {
        let chrome = PlayerChromeView()
        chrome.frame = CGRect(x: 0, y: 0, width: width, height: PlayerChromeView.bandHeight)
        chrome.layoutIfNeeded()
        return chrome
    }

    private func buttons(in chrome: PlayerChromeView) -> [UIButton] {
        var found: [UIButton] = []
        func collect(_ view: UIView) {
            for subview in view.subviews {
                if let button = subview as? UIButton { found.append(button) }
                collect(subview)
            }
        }
        collect(chrome)
        return found
    }

    @Test func everyButtonTakesItsOwnTaps() {
        let chrome = laidOutChrome()
        let buttons = buttons(in: chrome)
        #expect(buttons.count == 4)
        for button in buttons {
            let centre = chrome.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
            let hit = chrome.hitTest(centre, with: nil)
            #expect(hit === button || hit?.isDescendant(of: button) == true)
        }
    }

    @Test func theThreeRoomsAnswerALongPressAndTheWayBackDoesNot() {
        let chrome = laidOutChrome()
        let interactive = buttons(in: chrome).filter { button in
            button.interactions.contains { $0 is UIContextMenuInteraction }
        }
        #expect(interactive.count == 3)
    }

    @Test func hiddenChromeTakesNoTaps() {
        let chrome = laidOutChrome()
        chrome.setVisible(false, animated: false)
        let buttons = buttons(in: chrome)
        #expect(buttons.count == 4)
        for button in buttons {
            let centre = chrome.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
            #expect(chrome.hitTest(centre, with: nil) == nil)
        }
    }
}
