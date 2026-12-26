import XCTest

/// Opens the emotes with two real fingers on a demo stream's chat, by a tap and by a pull, on an iPhone and an iPad, and
/// checks that one finger still opens the letters. UI automation needs XCTest.
@MainActor
final class TwoFingerEmoteUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment = [
            "EMBR_DEMO": "1",
            "SHOT_ROUTE": "channel",
            "SHOT_CHANNEL": "lumenfox",
            "SHOT_CHATAS": "viewer"
        ]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["Chat Only"].firstMatch.waitForExistence(timeout: 20), "the stream never opened")
        wait(3)
    }

    private var emotes: XCUIElement { app.buttons["Resize emote keyboard"].firstMatch }
    private var letters: XCUIElement { app.keys["q"].firstMatch }

    /// A place in the lower chat, in points: `x` along the window, `up` from its foot.
    private func place(_ x: CGFloat, up: CGFloat) -> CGPoint {
        let frame = app.windows.firstMatch.frame
        return CGPoint(x: frame.width * x, y: frame.height - up)
    }

    /// Along the words of the newest messages: on the left of a phone, in the column beside the stream or under it.
    private static let spots: [(CGFloat, CGFloat)] = [(0.12, 0.3), (0.3, 0.55), (0.6, 0.8), (0.08, 0.92)]

    func testATapOpensTheEmotesWhereverItLands() throws {
        for (index, spot) in Self.spots.enumerated() {
            try TwoFingers.tap(place(spot.0, up: 120), place(spot.1, up: 170))
            XCTAssertTrue(emotes.waitForExistence(timeout: 5), "two fingers at \(spot) did not open the emotes")
            wait(0.8)
            keep("tap-\(index)")
            XCTAssertTrue(emotes.isHittable, "the tap opened something over the page")
            try TwoFingers.tap(place(spot.0, up: 480), place(spot.1, up: 500))
            XCTAssertTrue(emotes.waitForNonExistence(timeout: 5), "two fingers did not put the emotes away")
            wait(0.8)
        }
    }

    func testAPullOpensTheEmotes() throws {
        try TwoFingers.drag(place(0.3, up: 120), place(0.6, up: 140), by: CGVector(dx: 0, dy: -190))
        XCTAssertTrue(emotes.waitForExistence(timeout: 5), "pulling the chat up with two fingers did not open the emotes")
        wait(0.8)
        keep("pull")
    }

    func testOneFingerOpensTheLettersAndTwoGoOnToTheEmotes() throws {
        let window = app.windows.firstMatch
        let foot = window.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.97))
        foot.tap()
        XCTAssertTrue(letters.waitForExistence(timeout: 8), "one finger did not open the letters")
        XCTAssertFalse(emotes.exists)
        wait(0.8)
        try TwoFingers.tap(place(0.3, up: 460), place(0.6, up: 480))
        XCTAssertTrue(emotes.waitForExistence(timeout: 5), "two fingers did not go from the letters to the emotes")
        keep("from-letters")
        try TwoFingers.tap(place(0.3, up: 480), place(0.6, up: 500))
        XCTAssertTrue(emotes.waitForNonExistence(timeout: 5))
        wait(0.8)
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -190)))
        XCTAssertTrue(letters.waitForExistence(timeout: 8), "a pull with one finger did not open the letters")
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// Two fingers at places of the test's choosing. XCTest offers a two-finger tap in the middle of an element and no
/// two-finger drag at all, so these go through the event record its own gestures are made of. Both land and lift at once:
/// a finger whose neighbour comes or goes without it jumps in such a record, which no hand does.
@MainActor
enum TwoFingers {
    struct Unavailable: Error {}

    static func tap(_ first: CGPoint, _ second: CGPoint) throws {
        try perform([path(from: first, by: .zero, stays: 0.06), path(from: second, by: .zero, stays: 0.06)])
    }

    static func drag(_ first: CGPoint, _ second: CGPoint, by travel: CGVector) throws {
        try perform([path(from: first, by: travel, stays: 0.1), path(from: second, by: travel, stays: 0.1)])
    }

    private typealias Begin = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>
    private typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
    private typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
    private typealias Name = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<AnyObject>
    private typealias Send = @convention(c) (AnyObject, Selector, AnyObject, @escaping @Sendable @convention(block) (Bool, NSError?) -> Void) -> Void

    private static func method<Signature>(_ target: AnyObject, _ name: String, as type: Signature.Type) throws -> (Selector, Signature) {
        let selector = NSSelectorFromString(name)
        guard let found = class_getInstanceMethod(object_getClass(target), selector) else { throw Unavailable() }
        return (selector, unsafeBitCast(method_getImplementation(found), to: type))
    }

    private static func allocate(_ name: String) throws -> AnyObject {
        guard let type = NSClassFromString(name) as? NSObject.Type,
              let made = (type as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { throw Unavailable() }
        return made
    }

    private static func path(from start: CGPoint, by travel: CGVector, stays: Double) throws -> AnyObject {
        let blank = try allocate("XCPointerEventPath")
        let (begin, beginning) = try method(blank, "initForTouchAtPoint:offset:", as: Begin.self)
        let path = beginning(blank, begin, start, 0).takeUnretainedValue()
        var end = 0.0
        if travel != .zero {
            let (move, moving) = try method(path, "moveToPoint:atOffset:", as: Move.self)
            for step in 1...20 {
                let share = CGFloat(step) / 20
                end = 0.05 + Double(step) * 0.02
                moving(path, move, CGPoint(x: start.x + travel.dx * share, y: start.y + travel.dy * share), end)
            }
        }
        let (lift, lifting) = try method(path, "liftUpAtOffset:", as: Lift.self)
        lifting(path, lift, end + stays)
        return path
    }

    private static func perform(_ paths: [AnyObject]) throws {
        let blank = try allocate("XCSynthesizedEventRecord")
        let (name, naming) = try method(blank, "initWithName:interfaceOrientation:", as: Name.self)
        let record = naming(blank, name, "two fingers", UIInterfaceOrientation.portrait.rawValue).takeUnretainedValue()
        for path in paths { _ = record.perform(NSSelectorFromString("addPointerEventPath:"), with: path) }
        guard let synthesizer = XCUIDevice.shared.value(forKey: "eventSynthesizer") as AnyObject? else { throw Unavailable() }
        let (send, sending) = try method(synthesizer, "synthesizeEvent:completion:", as: Send.self)
        let done = XCTestExpectation(description: "two fingers lifted")
        sending(synthesizer, send, record) { _, _ in done.fulfill() }
        guard XCTWaiter.wait(for: [done], timeout: 10) == .completed else { throw Unavailable() }
    }
}
