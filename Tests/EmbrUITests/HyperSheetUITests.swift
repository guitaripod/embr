import XCTest

/// Opens the Hyper Low Latency sheet from the badge on a full-screen stream on an iPad held sideways, pulls it up and
/// down with a finger, and checks that it follows and that the app still answers.
@MainActor
final class HyperSheetUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the sheet stands over a sideways iPad here")
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = [
            "EMBR_DEMO": "1",
            "SHOT_ROUTE": "channelfullchat",
            "SHOT_CHANNEL": "lumenfox",
            "SHOT_FULLSCREENCHAT": "glass",
            "SHOT_HYPER": "1",
            "SHOT_FRAMEWATCH": "1",
        ]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
    }

    func testTheSheetGrowsAndShrinksOverAFullScreenStream() {
        let badge = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Hyper'")).firstMatch
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 5)
        for _ in 0..<4 where !(badge.exists && badge.isHittable) {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
        snap("0-stage")
        badge.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let grabber = app.buttons["Sheet Grabber"].firstMatch
        XCTAssertTrue(grabber.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        let resting = grabber.frame.minY
        pull(grabber, by: -400)
        let tall = grabber.frame.minY
        snap("1-tall")
        XCTAssertLessThan(tall, resting - 100, "the sheet did not grow")
        XCTAssertGreaterThan(tall, 64, "the sheet comes near the hidden status bar")
        pull(grabber, by: -90)
        XCTAssertEqual(grabber.frame.minY, tall, accuracy: 2, "the sheet did not come back from a pull past its height")
        pull(grabber, by: 330)
        XCTAssertGreaterThan(grabber.frame.minY, tall + 100, "the sheet did not shrink")
        snap("2-shrunk")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "the sheet did not close")
    }

    private func pull(_ element: XCUIElement, by distance: CGFloat) {
        let from = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: 600, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 1)
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
