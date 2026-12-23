import XCTest

/// Drives the handles between the picture and chat in the Page and Band layouts with real touches, on an iPhone and an
/// iPad: each one lies on its seam, moves it, puts chat away when it is pulled past the smallest size, and a swipe in
/// from the screen's edge brings chat back. UI automation needs XCTest.
@MainActor
final class FullscreenSeamUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testPageHandle() {
        open(layout: "page", held: .landscapeLeft)
        let handle = handle("Chat width")
        let picture = picture
        XCTAssertEqual(handle.frame.midX, picture.frame.maxX, accuracy: 24, "the handle is not on the page's seam")
        let widthBefore = picture.frame.width
        drag(handle, by: CGVector(dx: -90, dy: 0))
        XCTAssertLessThan(picture.frame.width, widthBefore - 40, "dragging the handle did not make chat wider")
        XCTAssertEqual(handle.frame.midX, picture.frame.maxX, accuracy: 24, "the handle did not follow its seam")
        snap("page-1-wider")
        drag(handle, by: CGVector(dx: 2000, dy: 0))
        checkPutAwayAndBack(handle, "page")
    }

    /// Chat's band starts near its smallest on a phone turned sideways and near its tallest on an iPad held upright, so
    /// the handle is dragged to where there is room.
    func testBandHandle() {
        open(layout: "band", held: .portrait)
        let handle = handle("Chat Height")
        let picture = picture
        XCTAssertEqual(handle.frame.midY, picture.frame.maxY, accuracy: 24, "the handle is not on the band's seam")
        let heightBefore = picture.frame.height
        let room: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 70 : -60
        drag(handle, by: CGVector(dx: 0, dy: room))
        XCTAssertGreaterThan((picture.frame.height - heightBefore) / room, 0.4, "dragging the handle did not change chat's height")
        XCTAssertEqual(handle.frame.midY, picture.frame.maxY, accuracy: 24, "the handle did not follow its seam")
        snap("band-1-dragged")
        drag(handle, by: CGVector(dx: 0, dy: 2000))
        checkPutAwayAndBack(handle, "band")
    }

    /// Opens the stream in a layout; an iPad is turned first, a phone turns by itself as full screen opens.
    private func open(layout: String, held orientation: UIDeviceOrientation) {
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = orientation }
        app = XCUIApplication()
        app.launchEnvironment = [
            "EMBR_DEMO": "1",
            "SHOT_ROUTE": "channelfullchat",
            "SHOT_CHANNEL": "lumenfox",
            "SHOT_EVENTSAFTER": "600",
            "SHOT_FULLSCREENCHAT": layout
        ]
        app.launch()
    }

    private var picture: XCUIElement {
        app.otherElements.matching(identifier: "fullscreen.picture").firstMatch
    }

    private func handle(_ label: String) -> XCUIElement {
        let handle = app.descendants(matching: .any)[label].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 20), "the handle never appeared")
        pause(2)
        return handle
    }

    private func drag(_ handle: XCUIElement, by offset: CGVector) {
        let grip = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let frame = app.windows.firstMatch.frame
        let end = CGPoint(
            x: min(max(handle.frame.midX + offset.dx, 2), frame.maxX - 2),
            y: min(max(handle.frame.midY + offset.dy, 2), frame.maxY - 2)
        )
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: end.x - handle.frame.midX, dy: end.y - handle.frame.midY)))
        pause(1.2)
    }

    private func checkPutAwayAndBack(_ handle: XCUIElement, _ name: String) {
        XCTAssertFalse(handle.exists && handle.isHittable, "pulling the handle past the smallest size did not put chat away")
        snap("\(name)-2-put-away")
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.999, dy: 0.5))
            .press(forDuration: 0.01, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        XCTAssertTrue(handle.waitForExistence(timeout: 3), "a swipe in from the edge did not bring chat back")
        pause(1)
        snap("\(name)-3-back")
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
