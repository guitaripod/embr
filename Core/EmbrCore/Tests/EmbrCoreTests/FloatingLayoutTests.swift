import Testing
@testable import EmbrCore

@Suite("FloatingLayout")
struct FloatingLayoutTests {
    private static let wide = 16.0 / 9

    @Test func theChatUnderAWidePictureMakesASquare() {
        let layout = FloatingLayout(.below, aspect: Self.wide, width: 640)
        #expect(layout.picture == .init(x: 0, y: 0, width: 640, height: 360))
        #expect(layout.chat == .init(x: 0, y: 360, width: 640, height: 280))
        #expect(layout.width == 640 && layout.height == 640)
    }

    @Test func theChatBesideAWidePictureTakesHalfItsWidth() throws {
        let layout = FloatingLayout(.beside, aspect: Self.wide, width: 960)
        let chat = try #require(layout.chat)
        #expect(chat.x == layout.picture.width && chat.height == layout.picture.height)
        #expect(abs(Double(chat.width) / Double(layout.picture.width) - 0.5) < 0.02)
    }

    @Test func aPictureHigherThanWideHasTheChatBesideIt() throws {
        let layout = FloatingLayout(.below, aspect: 9.0 / 16, width: 640)
        #expect(try #require(layout.chat).y == 0)
        #expect(layout.width > layout.height)
    }

    @Test func aPictureAloneIsAllThereIs() {
        let layout = FloatingLayout(.pictureOnly, aspect: 4.0 / 3, width: 480)
        #expect(layout.chat == nil)
        #expect(layout.picture == .init(x: 0, y: 0, width: 480, height: 360))
    }

    @Test(arguments: FloatingLayout.Arrangement.allCases)
    func everyEdgeIsEvenAndNothingOverlaps(_ arrangement: FloatingLayout.Arrangement) {
        for aspect in [0.0, .nan, .infinity, 0.2, 9.0 / 16, 1, 4.0 / 3, 1.6, Self.wide, 2.37, 9] {
            for width in stride(from: 1, through: 3001, by: 97) {
                let layout = FloatingLayout(arrangement, aspect: aspect, width: width)
                let boxes = [layout.picture] + (layout.chat.map { [$0] } ?? [])
                for box in boxes {
                    #expect([box.x, box.y, box.width, box.height].allSatisfy { $0.isMultiple(of: 2) })
                    #expect(box.width > 0 && box.height > 0)
                }
                #expect(boxes.reduce(0) { $0 + $1.width * $1.height } == layout.width * layout.height)
                #expect(layout.width * layout.height <= 1_020_000)
            }
        }
    }

    @Test func aFrameKeepsItsShapeAtEverySize() {
        for arrangement in FloatingLayout.Arrangement.allCases {
            let shape = FloatingLayout.shape(of: arrangement, aspect: Self.wide)
            for width in stride(from: 400, through: 1600, by: 50) {
                let layout = FloatingLayout(arrangement, aspect: Self.wide, width: width)
                #expect(abs(Double(layout.width) / Double(layout.height) - shape) < 0.03)
            }
        }
    }

    @Test(arguments: [FloatingLayout.Arrangement.below, .beside])
    func aWindowOpensAsAStripOfThePicture(_ arrangement: FloatingLayout.Arrangement) throws {
        for aspect in [4.0 / 3, 1.6, Self.wide, 2.37] {
            for width in stride(from: 400, through: 1600, by: 50) {
                let layout = FloatingLayout(arrangement, aspect: aspect, width: width)
                let rows = try #require(layout.opening)
                #expect(rows.lowerBound.isMultiple(of: 2) && rows.count.isMultiple(of: 2))
                #expect(rows.lowerBound >= 0 && rows.upperBound <= layout.height)
                #expect(abs(rows.lowerBound + rows.upperBound - layout.height) <= 4)
                #expect(Double(layout.width) / Double(rows.count) > 4.8)
            }
        }
    }

    @Test func aFrameHasNoMorePixelsThanTheDeviceCanDraw() {
        let layout = FloatingLayout(.below, aspect: Self.wide, width: 1191, mostPixels: 600_000)
        #expect(layout.width * layout.height <= 605_000)
        #expect(layout.width == layout.height)
    }

    @Test func lettersGrowMoreSlowlyThanTheWindow() {
        #expect(FloatingLayout.chatScale(forWidth: 212) == 0.72)
        #expect(FloatingLayout.chatScale(forWidth: 0) == 0.72)
        #expect(FloatingLayout.chatScale(forWidth: 60) == 0.64)
        #expect(FloatingLayout.chatScale(forWidth: 2000) == 1)
        let large = FloatingLayout.chatScale(forWidth: 380)
        #expect(large > 0.85 && large < 0.95)
    }
}
