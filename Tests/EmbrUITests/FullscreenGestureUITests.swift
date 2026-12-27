import XCTest

/// Drives the full-screen gestures on a demo stream in the Overlay layout with real touches on an iPad simulator, the
/// way a viewer would, and checks what each one did on the screen: the notice it showed, the card's handle moving,
/// leaving and coming back. A screenshot is kept after every step. UI automation needs XCTest.
@MainActor
final class FullscreenGestureUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the gestures are placed for an iPad held upright")
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment = [
            "EMBR_DEMO": "1",
            "SHOT_ROUTE": "channelfullchat",
            "SHOT_CHANNEL": "lumenfox",
            "SHOT_FULLSCREENCHAT": "glass",
            "SHOT_OVERLAYWIDTH": "standard"
        ]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(handle.waitForExistence(timeout: 20), "the Overlay card's handle never appeared")
        pause(1.5)
    }

    private var handle: XCUIElement {
        app.descendants(matching: .any)["Chat Width"].firstMatch
    }

    private var window: XCUIElement {
        app.windows.firstMatch
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    /// Whether the notice at the top of the stage says `text` within three seconds.
    private func notice(_ text: String, prefix: Bool = false) -> Bool {
        let notice = app.descendants(matching: .any)["fullscreen.notice"].firstMatch
        let said = NSPredicate(format: prefix ? "label BEGINSWITH %@" : "label == %@", text)
        return XCTWaiter.wait(for: [expectation(for: said, evaluatedWith: notice)], timeout: 3) == .completed
    }

    func testPictureGestures() {
        let picture = app.otherElements.matching(identifier: "fullscreen.picture").firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        picture.twoFingerTap()
        XCTAssertTrue(notice("Sound Off"), "a two-finger tap on the picture did not mute")
        snap("01-two-finger-tap-muted")
        pause(1.6)
        picture.twoFingerTap()
        XCTAssertTrue(notice("Sound On"))
        pause(1.6)
        picture.pinch(withScale: 2.2, velocity: 3)
        XCTAssertTrue(becomes(picture, "filled"), "pinching out did not fill the screen")
        snap("02-pinch-filled")
        pause(1.6)
        picture.pinch(withScale: 0.6, velocity: -1)
        XCTAssertTrue(becomes(picture, "fitted"), "pinching in did not fit the picture again")
        pause(1.6)
        point(0.3, 0.5).doubleTap()
        pause(1)
        XCTAssertFalse(handle.isHittable && handle.exists, "a double tap on the picture left chat showing")
        snap("03-double-tap-hid-chat")
        point(0.3, 0.5).doubleTap()
        XCTAssertTrue(handle.waitForExistence(timeout: 3), "a second double tap did not bring chat back")
    }

    func testHandleAndCardGestures() {
        let startX = handle.frame.midX
        let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -160, dy: 0)))
        pause(1)
        let widenedX = handle.frame.midX
        XCTAssertLessThan(widenedX, startX - 100, "dragging the handle did not widen the card")
        snap("10-handle-dragged-wider")
        handle.doubleTap()
        XCTAssertTrue(notice("Standard Width"), "a double tap on the handle did not reset the width")
        pause(1)
        XCTAssertEqual(handle.frame.midX, startX, accuracy: 4, "the reset did not bring back the standard width")
        snap("11-handle-double-tap-reset")
        pause(1.6)
        let card = app.otherElements.matching(identifier: "fullscreen.chatcard").firstMatch
        XCTAssertTrue(card.exists)
        card.twoFingerTap()
        XCTAssertTrue(notice("Overlay Opacity: ", prefix: true), "a two-finger tap on the card did not change its opacity")
        snap("12-card-two-finger-tap")
        pause(1.6)
        let widthBefore = handle.frame.midX
        let along = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        along.press(forDuration: 0.05, thenDragTo: along.withOffset(CGVector(dx: 0, dy: -70)))
        XCTAssertTrue(notice("Overlay Opacity: ", prefix: true), "dragging the handle up did not change the opacity")
        XCTAssertEqual(handle.frame.midX, widthBefore, accuracy: 4, "dragging the handle up changed the card's width")
        snap("12b-handle-dragged-up-opacity")
        pause(1.6)
        let grip = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 600, dy: 0)))
        pause(1.2)
        XCTAssertFalse(handle.exists && handle.isHittable, "pulling the handle past its smallest did not hide chat")
        snap("13-pulled-past-edge-hidden")
        let edge = point(0.998, 0.5)
        edge.press(forDuration: 0.01, thenDragTo: point(0.8, 0.5))
        XCTAssertTrue(handle.waitForExistence(timeout: 3), "a swipe in from the edge did not bring chat back")
        pause(1)
        snap("14-edge-swipe-back")
        handle.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Hide Overlay Chat"].waitForExistence(timeout: 3), "holding the handle did not open the Overlay options")
        snap("15-handle-menu")
    }

    /// Two fingers seldom land on one message. However far apart they are up and down the card, they fade it.
    func testTwoFingersOnDifferentMessagesFadeTheCard() throws {
        let card = app.otherElements.matching(identifier: "fullscreen.chatcard").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let middle = CGPoint(x: card.frame.midX, y: card.frame.midY)
        for apart in [0, 12, 24, 40, 64] as [CGFloat] {
            try TwoFingers.tap(CGPoint(x: middle.x - 38, y: middle.y + apart / 2), CGPoint(x: middle.x + 38, y: middle.y - apart / 2))
            XCTAssertTrue(notice("Overlay Opacity: ", prefix: true), "fingers \(apart) pt apart did not change the card's opacity")
            pause(2.4)
        }
        snap("20-two-messages-faded")
    }

    private func becomes(_ element: XCUIElement, _ value: String) -> Bool {
        let reached = NSPredicate(format: "value == %@", value)
        return XCTWaiter.wait(for: [expectation(for: reached, evaluatedWith: element)], timeout: 4) == .completed
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
