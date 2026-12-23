import Testing
import UIKit

@testable import Embr

/// What the player's title band and the bar of sound alone do with the room they have.
@MainActor
struct PlayerChromeTests {
    private static let title = "Glass Foundry, no-hit attempt #14: chat picks the loadout and the route"
    private let host = UIView(frame: CGRect(x: 0, y: 0, width: 874, height: 402))

    private func band(showsActions: Bool, cover: PictureCover = PictureCover()) -> PlayerChromeView {
        let band = PlayerChromeView(), room = PlayerRoom()
        band.titleText = Self.title
        band.setShowsActions(showsActions)
        host.addSubview(band)
        room.install(in: host)
        NSLayoutConstraint.activate([
            band.topAnchor.constraint(equalTo: host.topAnchor),
            band.leadingAnchor.constraint(equalTo: room.leadingAnchor),
            band.trailingAnchor.constraint(equalTo: room.trailingAnchor),
        ])
        room.setCover(cover)
        host.layoutIfNeeded()
        return band
    }

    /// Whether the title is as wide as its band beside the screen's corners and a window's own buttons, less `taken`.
    private func title(of band: PlayerChromeView, leaves taken: CGFloat) throws -> Bool {
        abs(try #require(label("Glass", in: band)).frame.width - band.besideWindowControls.layoutFrame.width + taken) < 0.5
    }

    private func label(_ text: String, in view: UIView) -> UILabel? {
        if let label = view as? UILabel, label.text?.contains(text) == true { return label }
        return view.subviews.lazy.compactMap { label(text, in: $0) }.first
    }

    @Test func theTitleTakesTheRoomTheButtonsLeave() throws {
        #expect(try title(of: band(showsActions: true), leaves: 232))
        #expect(try title(of: band(showsActions: false), leaves: 78))
    }

    @Test func theTitleEndsWhereTheChatCardBegins() throws {
        let onTheRight = band(showsActions: false, cover: PictureCover(right: 380, free: 494))
        #expect(onTheRight.frame == CGRect(x: 0, y: 0, width: 490, height: PlayerChromeView.bandHeight))
        #expect(try title(of: onTheRight, leaves: 78))
        let onTheLeft = band(showsActions: false, cover: PictureCover(left: 380, free: 494))
        #expect(onTheLeft.frame.minX == 384 && onTheLeft.frame.maxX == 874)
    }

    @Test func theBandSaysWhichTVHasThePicture() throws {
        let band = band(showsActions: true)
        #expect(label("Living Room", in: band) == nil)
        band.externalText = "Playing on Living Room"
        let name = try #require(label("Living Room", in: band))
        #expect(!name.isHidden && name.accessibilityLabel == "Playing on Living Room")
        band.externalText = nil
        #expect(name.isHidden)
    }

    @Test func soundAloneGoesBackAndToLiveAgain() throws {
        let bar = MiniPlayerBarView()
        bar.configure(name: "LumenFox", title: "Glass Foundry")
        let skip = try #require(find("mini.back", in: bar)), live = try #require(find("mini.live", in: bar))
        #expect(skip.isHidden && live.isHidden)
        bar.setRewind(RewindDisplay(furthest: 6, behind: nil))
        #expect(skip.isHidden)
        bar.setRewind(RewindDisplay(furthest: 240, behind: nil))
        #expect(!skip.isHidden && live.isHidden && label("Glass", in: bar) != nil)
        bar.setRewind(RewindDisplay(furthest: 240, behind: 100.4))
        #expect(!live.isHidden && label("−1:40", in: bar) != nil && live.accessibilityValue?.isEmpty == false)
        bar.setExternalRoute(ExternalRoute(deviceName: "Living Room"))
        #expect(live.isHidden && label("Living Room", in: bar) != nil)
        bar.setExternalRoute(nil)
        bar.setRewind(nil)
        #expect(skip.isHidden && live.isHidden && label("Glass", in: bar) != nil)
    }

    @Test func soundAloneSaysWhyNothingPlays() throws {
        let bar = MiniPlayerBarView()
        bar.configure(name: "LumenFox", title: "Glass Foundry")
        bar.setExternalRoute(ExternalRoute(deviceName: "Living Room"))
        let badge = try #require(badge(in: bar))
        #expect(!badge.isHidden)
        bar.setNotice("lumenfox is offline.")
        #expect(badge.isHidden && label("offline", in: bar) != nil && label("Living Room", in: bar) == nil)
        bar.setNotice(nil)
        #expect(!badge.isHidden && label("Living Room", in: bar) != nil)
    }

    private func badge(in view: UIView) -> UIView? {
        view.accessibilityLabel == String(localized: "Live") ? view : view.subviews.lazy.compactMap { badge(in: $0) }.first
    }

    private func find(_ identifier: String, in view: UIView) -> UIView? {
        view.accessibilityIdentifier == identifier ? view : view.subviews.lazy.compactMap { find(identifier, in: $0) }.first
    }
}
