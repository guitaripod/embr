import EmbrCore
import os
import Testing
import UIKit

@testable import Embr

/// The rows of Studio Activity at every height a list may give them before it has measured them.
@MainActor
@Suite struct ActivityRowTests {
    /// A symbol's baseline moves with its height. In a row prepared at the height the list guessed, the flame beside a
    /// member's name was squeezed, moved the row's baseline by that, was given another height for it, and so on for good,
    /// which held the app a few swipes down the page.
    @Test func aRowOfAnyHeightComesToRest() throws {
        let store = ActivityStore.sample(), member = try #require(StudioSample.members["sample-copperlark"])
        let moments = ActivityTimeline.moments(store.entries).filter { $0.shape == .person }.prefix(5)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        let isDone = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global().asyncAfter(deadline: .now() + 90) {
            precondition(isDone.withLock { $0 }, "a row is laid out for ever")
        }
        window.isHidden = false
        for moment in moments {
            for height in stride(from: 8.0, through: 130, by: 0.5) {
                let row = ActivityMomentCell(frame: CGRect(x: 0, y: 0, width: 375, height: height))
                row.show(moment, member: member, look: .studio, now: .now)
                window.addSubview(row)
                row.layoutIfNeeded()
                row.removeFromSuperview()
            }
        }
        isDone.withLock { $0 = true }
        window.isHidden = true
    }
}
