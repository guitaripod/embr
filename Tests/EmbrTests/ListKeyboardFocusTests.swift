import Testing
import UIKit

@testable import Embr

/// The arrow keys walk a browsing list, Return opens the row under them, and the ring follows.
@MainActor
@Suite struct ListKeyboardFocusTests {
    private final class Source: NSObject, UICollectionViewDataSource {
        let count: Int

        init(count: Int) {
            self.count = count
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            count
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath)
        }

        @objc func noop() {}
    }

    private final class Selection: NSObject, UICollectionViewDelegate {
        var opened: [IndexPath] = []

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            opened.append(indexPath)
        }
    }

    @MainActor
    private struct Fixture {
        let window: UIWindow
        let source: Source
        let list: UICollectionView
        let selection: Selection
        let focus: ListKeyboardFocus
        let commands: [UIKeyCommand]

        var ring: UIView? {
            list.subviews.first { $0.layer.borderWidth == 2 }
        }

        var ringPath: IndexPath? {
            guard let ring, !ring.isHidden else { return nil }
            let centre = CGPoint(x: ring.frame.midX, y: ring.frame.midY)
            return list.indexPathForItem(at: centre)
        }
    }

    private func makeFixture(count: Int = 8) -> Fixture {
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 320, height: 40)
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        let list = UICollectionView(frame: CGRect(x: 0, y: 0, width: 320, height: 200), collectionViewLayout: layout)
        list.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "cell")
        let source = Source(count: count)
        let selection = Selection()
        list.dataSource = source
        list.delegate = selection
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.addSubview(list)
        list.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        window.layoutIfNeeded()
        list.layoutIfNeeded()

        let focus = ListKeyboardFocus(collectionView: list, cornerRadius: 8)
        let commands = ListKeyboardFocus.keyCommands(action: #selector(Source.noop))
        return Fixture(window: window, source: source, list: list, selection: selection, focus: focus, commands: commands)
    }

    @Test func theFirstArrowLandsOnTheFirstRow() {
        let fixture = makeFixture()
        fixture.focus.handle(fixture.commands[1])
        #expect(fixture.ringPath == IndexPath(item: 0, section: 0))
    }

    @Test func theArrowsWalkDownUpAndAcross() {
        let fixture = makeFixture()
        fixture.focus.handle(fixture.commands[1])
        fixture.focus.handle(fixture.commands[1])
        #expect(fixture.ringPath == IndexPath(item: 1, section: 0))
        fixture.focus.handle(fixture.commands[3])
        #expect(fixture.ringPath == IndexPath(item: 2, section: 0))
        fixture.focus.handle(fixture.commands[2])
        #expect(fixture.ringPath == IndexPath(item: 1, section: 0))
        fixture.focus.handle(fixture.commands[0])
        #expect(fixture.ringPath == IndexPath(item: 0, section: 0))
    }

    @Test func returnOpensTheRowTheRingIsOn() {
        let fixture = makeFixture()
        fixture.focus.handle(fixture.commands[1])
        fixture.focus.handle(fixture.commands[1])
        fixture.focus.handle(fixture.commands[4])
        #expect(fixture.selection.opened == [IndexPath(item: 1, section: 0)])
    }

    @Test func theEndsHoldTheRingInPlace() {
        let fixture = makeFixture(count: 2)
        fixture.focus.handle(fixture.commands[0])
        #expect(fixture.ringPath == IndexPath(item: 1, section: 0))
        fixture.focus.handle(fixture.commands[1])
        #expect(fixture.ringPath == IndexPath(item: 1, section: 0))
    }

    @Test func clearingHidesTheRing() {
        let fixture = makeFixture()
        fixture.focus.handle(fixture.commands[1])
        fixture.focus.clear()
        #expect(fixture.ringPath == nil)
    }
}
