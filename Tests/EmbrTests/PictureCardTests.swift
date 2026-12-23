import Testing
import UIKit
@testable import Embr

@Suite("Where a card about the stream stands")
struct PictureCardTests {
    private typealias Place = PictureCard.Place

    private static func button(at x: CGFloat, foot: CGFloat) -> CGRect { CGRect(x: x, y: foot - 44, width: 44, height: 44) }

    /// What the card covers when UIKit stands it beside its strip.
    private static func card(_ place: Place, height: CGFloat = 1) -> CGRect? {
        place.strip.map { CGRect(x: $0.maxX + Place.gap, y: 0, width: place.width, height: height) }
    }

    @Test func hangsUnderTheButtonOfAWindowHeldUpright() {
        let place = Place.choose(button: Self.button(at: 640, foot: 540), picture: CGRect(x: 0, y: 74, width: 834, height: 469), room: CGRect(x: 0, y: 24, width: 834, height: 1150), fold: nil, isLeftToRight: true)
        #expect(place == Place(side: .up))
    }

    @Test(arguments: [CGSize(width: 1194, height: 834), CGSize(width: 1366, height: 1024)])
    func leavesThePictureAloneWhereTheChatIsWideEnough(window: CGSize) throws {
        let width = window.width - 360, room = CGRect(x: 0, y: 24, width: window.width, height: window.height - 44)
        let picture = CGRect(x: 0, y: 74, width: width, height: width * 9 / 16)
        let place = Place.choose(button: Self.button(at: width - 180, foot: room.maxY - 200), picture: picture, room: room, fold: nil, isLeftToRight: true)
        let card = try #require(Self.card(place))
        #expect(place.side == .left)
        #expect(!place.isOverPicture)
        #expect(card.minX >= picture.maxX)
        #expect(card.maxX <= room.maxX - Place.gap)
    }

    @Test func coversAStripOfThePictureBesideANarrowChat() throws {
        let picture = CGRect(x: 0, y: 82, width: 586, height: 330), room = CGRect(x: 0, y: 0, width: 867, height: 648)
        let place = Place.choose(button: Self.button(at: 376, foot: 402), picture: picture, room: room, fold: nil, isLeftToRight: true)
        let card = try #require(Self.card(place))
        #expect(place.width == Place.narrowest)
        #expect(card.maxX == room.maxX - Place.gap)
        #expect(picture.maxX - card.minX < 60)
    }

    @Test func standsOnTheFarSideOfTheFold() throws {
        let room = CGRect(x: 0, y: 0, width: 867, height: 648)
        let place = Place.choose(button: Self.button(at: 270, foot: 324), picture: CGRect(x: 0, y: 82, width: 455, height: 256), room: room, fold: .vertical(minX: 455, maxX: 499), isLeftToRight: true)
        let strip = try #require(place.strip), card = try #require(Self.card(place))
        #expect(strip.minX >= 499)
        #expect(card.maxX <= room.maxX - Place.gap + 1)
        #expect(!place.isOverPicture)
    }

    @Test func isMirroredWhereTheChatIsOnTheLeft() throws {
        let width: CGFloat = 1194, room = CGRect(x: 0, y: 24, width: width, height: 790)
        let button = Self.button(at: 650, foot: 540), picture = CGRect(x: 0, y: 74, width: 834, height: 469)
        let flip = { (rect: CGRect) in CGRect(x: width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height) }
        let place = Place.choose(button: button, picture: picture, room: room, fold: nil, isLeftToRight: true)
        let mirrored = Place.choose(button: flip(button), picture: flip(picture), room: flip(room), fold: nil, isLeftToRight: false)
        #expect(mirrored.side == .right)
        #expect(mirrored.width == place.width)
        #expect(mirrored.strip == place.strip.map(flip))
    }

    @Test func hangsUnderTheFoldOfAPhoneThatStandsLikeALaptop() throws {
        let room = CGRect(x: 0, y: 59, width: 669, height: 858)
        let place = Place.choose(button: Self.button(at: 460, foot: 424), picture: CGRect(x: 0, y: 80, width: 669, height: 376), room: room, fold: .horizontal(minY: 455, maxY: 495), isLeftToRight: true)
        #expect(place.side == .up)
        #expect(try #require(place.strip).minY >= 495)
    }

    @Test(arguments: [CGSize(width: 874, height: 402), CGSize(width: 678, height: 466), CGSize(width: 1194, height: 834)])
    func coversAPictureThatFillsTheWindowFromItsFarEdge(window: CGSize) throws {
        let room = CGRect(origin: .zero, size: window)
        let place = Place.choose(button: Self.button(at: window.width * 0.6, foot: window.height - 20), picture: room, room: room, fold: nil, isLeftToRight: true)
        let card = try #require(Self.card(place))
        #expect(place.isOverPicture)
        #expect(card.maxX == room.maxX - Place.gap)
        #expect(card.width <= max(Place.narrowest, window.width * 0.45))
    }

    @Test func staysInOneHalfOfAPictureThatFillsAFoldedWindow() throws {
        let room = CGRect(x: 0, y: 0, width: 867, height: 648)
        let place = Place.choose(button: Self.button(at: 400, foot: 620), picture: CGRect(x: 0, y: 0, width: 951, height: 669), room: room, fold: .vertical(minX: 455, maxX: 499), isLeftToRight: true)
        let card = try #require(Self.card(place))
        #expect(card.minX >= 499)
        #expect(card.maxX <= room.maxX - Place.gap + 1)
    }
}
