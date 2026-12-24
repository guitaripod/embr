import Testing
import UIKit
@testable import Embr

@MainActor
struct ChatKeyboardMotionTests {
    /// What stands on the anchor's guide used to jump to the keyboard's next place before the keyboard had moved.
    @Test func aPageOnTheAnchorMovesInsideTheKeyboardsAnimation() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let page = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        window.addSubview(page)
        window.isHidden = false
        defer { window.isHidden = true }
        let anchor = KeyboardAnchorView(filling: page)
        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(bar)
        let bottom = bar.bottomAnchor.constraint(equalTo: page.bottomAnchor)
        NSLayoutConstraint.activate([
            bottom, bar.heightAnchor.constraint(equalToConstant: 50),
            bar.leadingAnchor.constraint(equalTo: page.leadingAnchor), bar.trailingAnchor.constraint(equalTo: page.trailingAnchor)
        ])
        page.layoutIfNeeded()
        #expect(bar.frame.maxY == 600)

        var told = 0
        anchor.onMove = { move in
            told += 1
            #expect(move.duration == 0.25)
            bottom.constant = -300
        }
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [
            UIResponder.keyboardAnimationDurationUserInfoKey: 0.25,
            UIResponder.keyboardAnimationCurveUserInfoKey: UInt(7)
        ])

        #expect(told == 1)
        #expect(bar.frame.maxY == 300, "the page waited for a later layout, outside the keyboard's animation")
        #expect(bar.layer.animationKeys()?.isEmpty == false, "the bar jumped")
        #expect(anchor.latestMove?.isFresh == true)
    }

    @Test func rowsHeldForTheKeyboardKeepWhatTheySaid() {
        let mention = ChatSnapshot(rows: [], isPaused: true, newCount: 3, relayout: true, alerts: 1)
        let next = ChatSnapshot(rows: [], isPaused: false, newCount: 0, alerts: 2)

        let shown = next.following(mention)

        #expect(shown.alerts == 3)
        #expect(shown.relayout)
        #expect(!shown.isPaused)
        #expect(shown.newCount == 0)
    }
}
