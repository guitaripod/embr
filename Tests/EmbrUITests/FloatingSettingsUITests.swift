import XCTest

/// The drawn choices of Settings › Video › Floating Player answer a finger, and the rows under them follow.
@MainActor
final class FloatingSettingsUITests: XCTestCase {
    func testTheDrawnChoicesAnswerAndTheirRowsFollow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["EMBR_DEMO": "1", "SHOT_ROUTE": "settings", "SHOT_SETTINGSPAGE": "floating"]
        app.launch()
        let lines = app.staticTexts["Lines of Chat"].firstMatch
        XCTAssertTrue(app.buttons["Player with Chat"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Player with Chat"].firstMatch.isSelected && lines.exists)
        app.buttons["Small Player"].firstMatch.tap()
        XCTAssertTrue(lines.waitForNonExistence(timeout: 3), "a small player has no lines of chat to set")
        XCTAssertTrue(app.buttons["Small Player"].firstMatch.isSelected)
        keep("small", of: app)
        app.swipeUp()
        let beside = app.buttons["Chat Beside"].firstMatch
        XCTAssertTrue(beside.waitForExistence(timeout: 3))
        beside.tap()
        XCTAssertTrue(beside.isSelected)
        keep("beside", of: app)
        app.swipeUp()
        app.staticTexts["Restore Defaults"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Restore Defaults"].firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertFalse(beside.isSelected)
        keep("restored", of: app)
    }

    private func keep(_ name: String, of app: XCUIApplication) {
        Thread.sleep(forTimeInterval: 2.2)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
