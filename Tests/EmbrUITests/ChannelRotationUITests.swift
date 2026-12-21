import XCTest

/// Turns a demo stream's channel page sideways and back again and again on a phone, the way crash card
/// 0fc108969e8182f3 (Embr 1.8.0) ended: iOS killed the app for blocking a scene update while the page rebuilt its
/// full-screen stage inside a layout pass. Each turn must reach the full-screen stage sideways and the page upright,
/// with the app still answering.
@MainActor
final class ChannelRotationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "a phone goes full screen when turned sideways")
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = [
            "EMBR_DEMO": "1",
            "SHOT_ROUTE": "channel",
            "SHOT_CHANNEL": "lumenfox"
        ]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    private var stage: XCUIElement {
        app.otherElements.matching(identifier: "fullscreen.picture").firstMatch
    }

    func testTurningSidewaysAndBackKeepsAnswering() {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        Thread.sleep(forTimeInterval: 4)
        for turn in 1...8 {
            XCUIDevice.shared.orientation = turn.isMultiple(of: 2) ? .landscapeRight : .landscapeLeft
            XCTAssertTrue(stage.waitForExistence(timeout: 6), "turn \(turn): the full-screen stage never appeared sideways")
            XCUIDevice.shared.orientation = .portrait
            let gone = NSPredicate(format: "exists == false")
            XCTAssertEqual(
                XCTWaiter.wait(for: [expectation(for: gone, evaluatedWith: stage)], timeout: 6), .completed,
                "turn \(turn): the page stayed full screen upright"
            )
            XCTAssertEqual(app.state, .runningForeground, "turn \(turn): the app is no longer running")
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "after-eight-turns"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
