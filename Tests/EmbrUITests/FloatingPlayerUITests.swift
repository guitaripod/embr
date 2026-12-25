import XCTest

/// Takes the stream a viewer left through its sizes by finger: a pull down folds it onto the tab bar and a second one puts
/// it away, a pull up opens it again, a tap opens the channel, and the tab bar under it goes on working.
@MainActor
final class FloatingPlayerUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = ["EMBR_DEMO": "1", "SHOT_ROUTE": "floating", "SHOT_CHANNEL": "lumenfox", "SHOT_CHATRATE": "1"]
        app.launch()
        XCTAssertTrue(close.waitForExistence(timeout: 20), "the player never came")
        try await Task.sleep(for: .seconds(1))
    }

    private var close: XCUIElement { app.buttons["Close Player"].firstMatch }

    private func pull(by distance: CGFloat) {
        let start = close.coordinate(withNormalizedOffset: CGVector(dx: -1.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: .slow, thenHoldForDuration: 0.2)
        Thread.sleep(forTimeInterval: 1)
    }

    func testAFingerFoldsOpensAndPutsItAway() {
        let open = close.frame.midY
        pull(by: 110)
        XCTAssertGreaterThan(close.frame.midY, open + 20, "a pull down did not fold it")
        let folded = close.frame.midY
        pull(by: -110)
        XCTAssertLessThan(close.frame.midY, folded - 20, "a pull up did not open it")
        pull(by: 110)
        pull(by: 70)
        XCTAssertTrue(close.waitForNonExistence(timeout: 4), "a pull down on the folded player did not put it away")
    }

    func testATapOpensTheChannelAndGoingBackBringsItBack() {
        close.coordinate(withNormalizedOffset: CGVector(dx: -5, dy: 0.2)).tap()
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), "a tap did not open the channel")
        Thread.sleep(forTimeInterval: 1)
        back.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 6), "the player did not come back")
    }

    func testTheRoomsUnderItStillAnswer() throws {
        let library = app.buttons["Library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 4))
        library.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 6), "the tab bar did not answer under the player")
        XCTAssertTrue(close.exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
    }
}
