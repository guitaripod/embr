import XCTest

/// Sharing by hand in the demo world: a line of chat goes along with a channel's link, a message becomes a picture, and a
/// link in Search opens what it names.
@MainActor
final class SharingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ environment: [String: String]) {
        app.launchEnvironment = environment.merging(["EMBR_DEMO": "1"]) { mine, _ in mine }
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testALineOfChatGoesWithTheLink() {
        launch(["SHOT_ROUTE": "channel", "SHOT_CHANNEL": "lumenfox"])
        let share = app.buttons["channel.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 20))
        share.tap()
        let addMessage = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Add a Chat Message'")).firstMatch
        XCTAssertTrue(addMessage.waitForExistence(timeout: 15), "the share sheet has no Add a Chat Message")
        snap("share-sheet")
        addMessage.tap()
        XCTAssertTrue(app.navigationBars["Chat Message"].waitForExistence(timeout: 10), "the composer did not open after the sheet closed")
        let field = app.textFields["Say something"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["share.line"].isEnabled)
        field.typeText("this boss again")
        XCTAssertTrue(app.buttons["share.line"].isEnabled)
        snap("composer")
        app.buttons["share.line"].tap()
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Copy Twitch Link'")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 15), "the sheet with the written line did not open")
        XCTAssertFalse(addMessage.exists, "a link that has its line offers another")
        snap("sheet-with-line")
    }

    func testAChatMessageBecomesAPicture() {
        launch(["SHOT_ROUTE": "channelchat", "SHOT_CHANNEL": "lumenfox"])
        let message = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'cheesed with the bow'")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        message.press(forDuration: 1)
        let share = app.buttons["Share Message"]
        XCTAssertTrue(share.waitForExistence(timeout: 5), "the message menu has no Share Message")
        share.tap()
        XCTAssertTrue(app.navigationBars["Share Message"].waitForExistence(timeout: 10))
        app.switches["Hide Names"].firstMatch.tap()
        snap("picture")
        app.buttons["share.picture"].tap()
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save Image'")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 15), "the picture did not reach the share sheet")
        snap("picture-sheet")
    }

    func testATwitchLinkInSearchOpensItsChannel() {
        launch(["SHOT_ROUTE": "search"])
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("twitch.tv/lumenfox\n")
        XCTAssertTrue(app.buttons["channel.share"].waitForExistence(timeout: 15), "the link was searched for instead of opened")
        snap("link-opened")
    }
}
