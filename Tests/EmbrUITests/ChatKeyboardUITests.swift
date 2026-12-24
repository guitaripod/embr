import XCTest

/// Writes in the chat beside a demo stream on an iPad, turning it and raising the emote keyboard on the way. The message
/// field must stand right on whichever keyboard is up: after a turn it used to open at the top of the chat over empty
/// space (bug report J47YTQSC), and a raised emote keyboard covered it.
@MainActor
final class ChatKeyboardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the chat stands beside the stream on an iPad")
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = [
            "EMBR_DEMO": "1",
            "SHOT_ROUTE": "channel",
            "SHOT_CHANNEL": "lumenfox",
            "SHOT_CHATAS": "viewer"
        ]
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private func launchWriting() {
        app.launchEnvironment["SHOT_KEYBOARD"] = "system"
        app.launch()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 20), "the system keyboard never came up")
        settle()
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    /// The message field's own button: the system keyboard's return key is called Send as well, further down.
    private var send: XCUIElement {
        let buttons = app.buttons.matching(NSPredicate(format: "label == 'Send'")).allElementsBoundByIndex
        return buttons.min { $0.frame.minY < $1.frame.minY } ?? app.buttons["Send"].firstMatch
    }

    private var grabber: XCUIElement { app.buttons["Resize emote keyboard"].firstMatch }

    /// The emote keyboard's own way back to the system keyboard, in its bottom corner.
    private var backToLetters: XCUIElement {
        let buttons = app.buttons.matching(NSPredicate(format: "label == 'Keyboard'")).allElementsBoundByIndex
        return buttons.max { $0.frame.minY < $1.frame.minY } ?? app.buttons["Keyboard"].firstMatch
    }

    func testFieldOpensOnTheKeyboardAfterATurn() {
        app.launch()
        XCTAssertTrue(app.buttons["Chat Only"].firstMatch.waitForExistence(timeout: 20), "the stream never opened")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 2)
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.97)).tap()
        let letters = app.keys["q"].firstMatch
        XCTAssertTrue(letters.waitForExistence(timeout: 8), "a tap on the chat never brought the keyboard")
        settle()
        keep("0-opened-after-a-turn")
        XCTAssertLessThan(send.frame.maxY, letters.frame.minY, "the message field lies under the keyboard")
        XCTAssertGreaterThan(send.frame.maxY, letters.frame.minY - 120, "the message field stands away from the keyboard")
    }

    func testFieldStaysOnTheKeyboardThroughARaiseAndATurn() {
        launchWriting()
        let resting = send.frame.minY
        app.buttons["Emotes"].firstMatch.tap()
        XCTAssertTrue(grabber.waitForExistence(timeout: 5), "the emote keyboard never came up")
        settle()
        keep("1-emotes")
        XCTAssertEqual(send.frame.minY, resting, accuracy: 2, "switching to emotes moved the message field")
        grabber.tap()
        settle()
        keep("2-raised")
        XCTAssertLessThan(send.frame.minY, resting - 60, "the emote keyboard was not raised")
        XCTAssertLessThanOrEqual(send.frame.maxY, grabber.frame.minY, "the raised keyboard covers the message field")
        XCTAssertTrue(send.isHittable, "something lies over the message field above a raised keyboard")
        XCUIDevice.shared.orientation = .portrait
        settle(sideways: false)
        keep("3-upright")
        XCTAssertEqual(send.frame.maxY, grabber.frame.minY, accuracy: 24, "a gap opened over the emote keyboard upright")
        XCUIDevice.shared.orientation = .landscapeLeft
        settle()
        keep("4-sideways-again")
        XCTAssertEqual(send.frame.maxY, grabber.frame.minY, accuracy: 24, "a gap opened over the emote keyboard sideways")
        backToLetters.tap()
        settle()
        keep("5-letters")
        XCTAssertEqual(send.frame.minY, resting, accuracy: 2, "the message field left the keyboard's top edge")
    }

    /// Waits until the window has turned the way asked for and the message field has stood still for a second.
    private func settle(sideways: Bool = true) {
        var last = CGRect.null
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            let window = app.windows.firstMatch.frame
            let frame = send.frame
            if (window.width > window.height) == sideways, frame == last { return }
            last = frame
        }
        XCTFail("the message field never came to rest")
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
