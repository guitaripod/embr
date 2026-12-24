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
    @Test(arguments: [UIContentSizeCategory.large, .extraExtraExtraLarge])
    func aRowOfAnyHeightComesToRest(size: UIContentSizeCategory) throws {
        let store = ActivityStore.sample(), member = try #require(StudioSample.members["sample-copperlark"])
        let moments = ActivityTimeline.moments(store.entries).filter { $0.shape == .person }.prefix(5)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        let isDone = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global().asyncAfter(deadline: .now() + 90) {
            precondition(isDone.withLock { $0 }, "a row is laid out for ever")
        }
        window.traitOverrides.preferredContentSizeCategory = size
        window.isHidden = false
        for moment in moments {
            for height in stride(from: 8.0, through: 130, by: 0.5) {
                let row = ActivityMomentCell(frame: CGRect(x: 0, y: 0, width: 375, height: height))
                row.traitOverrides.preferredContentSizeCategory = size
                row.show(moment, member: member, look: .studio, now: .now)
                window.addSubview(row)
                row.layoutIfNeeded()
                row.removeFromSuperview()
            }
        }
        isDone.withLock { $0 = true }
        window.isHidden = true
    }

    /// A new follow shows both rows again inside the list's own animation. Their numbers and chips are built anew then,
    /// and used to fly in from a corner as squares.
    @Test func numbersAndRegularsShownAgainStandWhereTheyBelong() throws {
        let store = ActivityStore.sample()
        let people = ActivityTimeline.regulars(entries: store.entries, streams: store.streams, since: .distantPast)
        #expect(people.count > 1)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.isHidden = false
        defer { window.isHidden = true }
        let regulars = ActivityRegularsCell(frame: CGRect(x: 0, y: 0, width: 375, height: 110))
        let overview = ActivityOverviewCell(frame: CGRect(x: 0, y: 120, width: 375, height: 200))
        let show = {
            regulars.show(people, isSample: true, look: .studio)
            overview.show(nil, toThank: 3, look: .studio, now: .now)
            [regulars, overview].forEach { $0.layoutIfNeeded() }
        }
        [regulars, overview].forEach(window.addSubview)
        show()
        UIView.animate(withDuration: 5, animations: show)
        for cell in [regulars, overview] {
            let moving = Self.layers(cell.contentView.layer).filter { !($0.animationKeys() ?? []).isEmpty }
            #expect(moving.isEmpty, "\(type(of: cell)): \(moving.flatMap { $0.animationKeys() ?? [] })")
        }
    }

    private static func layers(_ layer: CALayer) -> [CALayer] {
        [layer] + (layer.sublayers ?? []).flatMap(layers)
    }
}
