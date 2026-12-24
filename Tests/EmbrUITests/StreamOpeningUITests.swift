import XCTest

/// Opens a demo stream from its row in Top, where its picture grows into the player, and leaves it every way there is:
/// the page's Back, and a swipe in from the leading edge. A pull down on the chat or the picture and a swipe that starts
/// inside the page belong to the page and must leave it open.
@MainActor
final class StreamOpeningUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "on an iPad a swipe from the edge brings the rooms over the page")
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = ["EMBR_DEMO": "1", "SHOT_ROUTE": "top"]
        app.launch()
    }

    private var row: XCUIElement {
        app.cells.matching(NSPredicate(format: "label BEGINSWITH 'PixelPilgrim'")).firstMatch
    }

    private var back: XCUIElement { app.buttons["Back"].firstMatch }

    private func open() {
        XCTAssertTrue(row.waitForExistence(timeout: 15), "Top never listed the stream")
        row.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 8), "the channel page never opened")
        Thread.sleep(forTimeInterval: 1.2)
    }

    private func drag(from start: CGVector, to end: CGVector) {
        app.coordinate(withNormalizedOffset: start)
            .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: end), withVelocity: .fast, thenHoldForDuration: 0)
        Thread.sleep(forTimeInterval: 1.2)
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testAStreamOpensFromItsPictureAndGoesBackToIt() {
        open()
        keep("opened")
        back.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6) && row.isHittable, "Back did not return to the list")
        keep("back-by-button")

        open()
        drag(from: CGVector(dx: 0.002, dy: 0.6), to: CGVector(dx: 0.9, dy: 0.6))
        XCTAssertTrue(row.waitForExistence(timeout: 6) && row.isHittable, "a swipe from the edge did not go back")
        keep("back-by-swipe")

        open()
        drag(from: CGVector(dx: 0.5, dy: 0.5), to: CGVector(dx: 0.5, dy: 0.9))
        XCTAssertTrue(back.exists && !row.isHittable, "a pull down on the chat closed the page")
        drag(from: CGVector(dx: 0.5, dy: 0.2), to: CGVector(dx: 0.5, dy: 0.6))
        XCTAssertFalse(row.isHittable, "a pull down on the picture closed the page")
        drag(from: CGVector(dx: 0.4, dy: 0.6), to: CGVector(dx: 0.95, dy: 0.6))
        XCTAssertFalse(row.isHittable, "a swipe inside the page closed it")
        keep("still-open")
    }
}
