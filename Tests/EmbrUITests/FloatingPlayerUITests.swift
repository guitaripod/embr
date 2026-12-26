import XCTest

/// Takes the stream a viewer left through its sizes by finger: a pull down folds it onto the tab bar and a second one puts
/// it away, a pull up opens it again, a tap opens the channel, and the tab bar under it goes on working.
@MainActor
final class FloatingPlayerUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ route: [String: String]) {
        app.launchEnvironment = ["EMBR_DEMO": "1", "SHOT_CHATRATE": "1"].merging(route) { $1 }
        app.launch()
    }

    private func float() {
        launch(["SHOT_ROUTE": "floating", "SHOT_CHANNEL": "lumenfox"])
        XCTAssertTrue(close.waitForExistence(timeout: 20), "the player never came")
        Thread.sleep(forTimeInterval: 1)
    }

    /// Opens a stream out of its picture in Top, as a tap on its row does.
    private func openFromTop() {
        launch(["SHOT_ROUTE": "opentop", "SHOT_BACKAT": "900"])
        XCTAssertTrue(back.waitForExistence(timeout: 20), "the stream never opened")
        Thread.sleep(forTimeInterval: 2)
    }

    private var back: XCUIElement { app.buttons["Back"].firstMatch }

    /// A swipe in from the leading edge as far as a share of the window's width, held there and let go.
    private func swipeBack(to share: CGFloat, holding seconds: TimeInterval = 0.4) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.6))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: share, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: seconds)
    }

    private var close: XCUIElement { app.buttons["Close Player"].firstMatch }

    private func pull(by distance: CGFloat) {
        let start = close.coordinate(withNormalizedOffset: CGVector(dx: -1.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: .slow, thenHoldForDuration: 0.2)
        Thread.sleep(forTimeInterval: 1)
    }

    func testASwipeBackLeavesThePlayerInTheRoom() {
        openFromTop()
        swipeBack(to: 0.8)
        XCTAssertTrue(close.waitForExistence(timeout: 2), "the player was not there after a swipe back")
        XCTAssertTrue(back.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Pause"].firstMatch.exists, "the stream did not go on")
    }

    func testASwipeBackTurnedAroundLeavesTheStreamOnItsPage() {
        openFromTop()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.8)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.buttons["Log In"].firstMatch.exists, "the page left all the same")
        XCTAssertFalse(close.exists, "the player stayed behind")
        if !back.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap() }
        XCTAssertTrue(back.waitForExistence(timeout: 3))
        back.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 2), "the stream was lost on the way")
        XCTAssertTrue(app.buttons["Pause"].firstMatch.exists)
    }

    func testAFingerFoldsOpensAndPutsItAway() {
        float()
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
        float()
        close.coordinate(withNormalizedOffset: CGVector(dx: -5, dy: 0.2)).tap()
        XCTAssertTrue(back.waitForExistence(timeout: 8), "a tap did not open the channel")
        Thread.sleep(forTimeInterval: 1)
        back.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 6), "the player did not come back")
    }

    func testTheRoomsUnderItStillAnswer() throws {
        float()
        let library = app.buttons["Library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 4))
        library.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 6), "the tab bar did not answer under the player")
        XCTAssertTrue(close.exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
    }
}
