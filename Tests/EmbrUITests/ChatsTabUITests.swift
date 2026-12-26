import XCTest

/// Goes about in the Chats tab with a finger: the capsules stand in the bar's own row, where the bar must let them be
/// touched and keep its buttons, and a tap on the chat brings its message field up on the keyboard.
@MainActor
final class ChatsTabUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = [
            "EMBR_DEMO": "1",
            "SHOT_ROUTE": "chats",
            "SHOT_CHATAS": "emberfan",
            "SHOT_MEMBER": "1",
            "SHOT_CHATRATE": "1",
            "SHOT_CHATSTYLES": "inferno,strawberry-milk,neon-grid",
            "SHOT_CHATS": "lumenfox,pixelpilgrim,northerncrane"
        ]
        app.launch()
        XCTAssertTrue(capsule("LumenFox").waitForExistence(timeout: 20), "the chats never opened")
        try await Task.sleep(for: .seconds(2))
    }

    private func capsule(_ name: String) -> XCUIElement {
        app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private var send: XCUIElement {
        let buttons = app.buttons.matching(NSPredicate(format: "label == 'Send'")).allElementsBoundByIndex
        return buttons.min { $0.frame.minY < $1.frame.minY } ?? app.buttons["Send"].firstMatch
    }

    func testACapsuleInTheBarsRowTakesItsChatToTheFront() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "the rooms fill the bar's row on an iPad")
        let brush = app.buttons["Style Chat"].firstMatch
        XCTAssertEqual(capsule("LumenFox").frame.midY, brush.frame.midY, accuracy: 4, "the capsules are not in the bar's row")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: brush.frame.minX - 40, dy: brush.frame.midY)).tap()
        XCTAssertTrue(capsule("PixelPilgrim").wait(for: \.isSelected, toEqual: true, timeout: 5), "a tap on a capsule never reached it")
        brush.tap()
        XCTAssertTrue(app.navigationBars.buttons["Done"].firstMatch.waitForExistence(timeout: 5) || app.sheets.firstMatch.exists || !brush.isHittable, "the brush no longer opens the style sheet")
    }

    /// Held sideways and upright again, the page's name came back over the capsules and the whole chat stayed blurred.
    func testATurnAndBackLeavesTheTabAsItWas() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "an iPad's bar keeps its rooms in the row")
        defer { XCUIDevice.shared.orientation = .portrait }
        for turn in 1 ... 2 {
            for (name, orientation) in [("sideways", UIDeviceOrientation.landscapeLeft), ("upright", .portrait)] {
                XCUIDevice.shared.orientation = orientation
                Thread.sleep(forTimeInterval: 3)
                let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                picture.name = "\(name)-\(turn)"
                picture.lifetime = .keepAlways
                add(picture)
                XCTAssertFalse(app.navigationBars.staticTexts["Chats"].exists, "the page's name lies over the capsules, \(name)")
                guard orientation != .portrait else { continue }
                let closers = app.buttons.matching(NSPredicate(format: "label == 'Close Chat'")).allElementsBoundByIndex.map(\.frame).sorted { $0.minX < $1.minX }
                XCTAssertEqual(closers.count, 2, "two chats do not stand side by side")
                XCTAssertEqual(closers[0].maxX, app.frame.midX, accuracy: 30, "the first chat is not half as wide as the screen, turn \(turn)")
            }
        }
        XCTAssertEqual(capsule("LumenFox").frame.midY, app.buttons["Style Chat"].firstMatch.frame.midY, accuracy: 4)
    }

    func testTheLastCapsuleAddsAChat() {
        let row = capsule("LumenFox").frame.midY
        let add = app.cells["Add a Chat"].firstMatch
        for _ in 0..<4 where !add.exists || add.frame.maxX > app.frame.maxX - 60 {
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width * 0.7, dy: row))
            start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: -app.frame.width * 0.5, dy: 0)))
        }
        add.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), "the last capsule never opened the picker")
    }

    func testATapOnTheChatOpensItsFieldOnTheKeyboardAndASecondClosesIt() {
        let foot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.86))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        foot.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), "a tap on the chat never brought the keyboard")
        Thread.sleep(forTimeInterval: 1)
        let field = send.frame, keyboard = app.keyboards.firstMatch.frame
        XCTAssertLessThanOrEqual(field.maxY, keyboard.minY + 1, "the message field lies under the keyboard")
        XCTAssertGreaterThan(field.maxY, keyboard.minY - 120, "the message field stands away from the keyboard")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: field.minY - 120)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "a second tap never put the keyboard away")
    }

    func testWritingMovesFromOneColumnToTheNext() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "a phone shows one chat at a time")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.9)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1)
        let first = send.frame, top = app.keyboards.firstMatch.frame.minY
        XCTAssertLessThan(first.maxX, app.frame.midX, "the first chat's field is not in its column")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width * 0.8, dy: top - 160)).tap()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "moving to the chat beside it put the keyboard away")
        XCTAssertGreaterThan(send.frame.minX, app.frame.midX, "the second chat's field never opened")
        XCTAssertEqual(send.frame.maxY, first.maxY, accuracy: 2, "the second chat's field stands elsewhere")
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "second-column"
        picture.lifetime = .keepAlways
        add(picture)
    }
}
