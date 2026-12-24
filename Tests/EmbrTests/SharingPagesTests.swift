import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

@MainActor
@Suite struct SharingPagesTests {
    private func clip(url: String?) -> Clip {
        Clip(
            id: "CalmClipSlug", broadcasterID: "1", broadcasterName: "Streamer", creatorName: "clipper", title: "What a shot", viewCount: 10,
            createdAt: Date(timeIntervalSince1970: 0), thumbnailURL: nil, url: url.flatMap(URL.init(string:)))
    }

    private func video(type: String = "archive") -> VideoOnDemand {
        VideoOnDemand(
            id: "2345678901", userID: "1", userLogin: "streamer", userName: "Streamer", title: "Ranked all night",
            createdAt: Date(timeIntervalSince1970: 0), publishedAt: Date(timeIntervalSince1970: 0),
            thumbnailURLTemplate: "https://static-cdn.jtvnw.net/x/%{width}x%{height}.jpg", viewCount: 0, durationSeconds: 7200, type: type)
    }

    @Test func aClipLeadsToItsPageUnderItsChannel() {
        #expect(SharePage.clip(clip(url: "https://www.twitch.tv/streamer/clip/CalmClipSlug")).link.url().absoluteString == "https://embr.midgarcorp.cc/streamer/clip/CalmClipSlug")
        #expect(SharePage.clip(clip(url: "https://clips.twitch.tv/CalmClipSlug")).link.url().absoluteString == "https://embr.midgarcorp.cc/clip/CalmClipSlug")
        #expect(SharePage.clip(clip(url: nil)).link.url().absoluteString == "https://embr.midgarcorp.cc/clip/CalmClipSlug")
    }

    @Test func aBroadcastIsSharedAtTheMomentOnScreenAndFromTheStartNearIt() {
        #expect(SharePage.video(video(), at: 3_723.4).link.url().absoluteString == "https://embr.midgarcorp.cc/videos/2345678901?t=1h2m3s")
        #expect(SharePage.video(video(), at: 2).link.url().absoluteString == "https://embr.midgarcorp.cc/videos/2345678901")
        #expect(SharePage.video(video()).title == "Ranked all night")
    }

    @Test func aMessageOfAReplayedChatLeadsToWhereItWasWritten() {
        let message = ChatMessage(
            id: "1", channelID: "1", timestamp: Date(timeIntervalSince1970: 3_725.4), author: ChatUser(id: "2", login: "ville", displayName: "Ville"),
            fragments: [.text("KEKW look")])
        #expect(SharePage.video(video(), with: message)?.link.url().absoluteString == "https://embr.midgarcorp.cc/videos/2345678901?t=1h2m3s")
        #expect(SharePage.video(video(type: "highlight"), with: message) == nil)
    }

    @Test func aLiveStreamIsSharedAtAMomentOfItsRecording() {
        let recording = RunningRecording(id: "2345678901", createdAt: Date(timeIntervalSince1970: 0))
        let room = SharePage.Room(id: "1", login: "streamer", name: "Streamer")
        let page = SharePage.recording(recording, at: 3_723.4, title: "Ranked all night", artwork: nil, of: room)
        #expect(page.link.url().absoluteString == "https://embr.midgarcorp.cc/videos/2345678901?t=1h2m3s" && page.title == "Ranked all night")
        let first = SharePage.recording(recording, at: -3, title: "", artwork: nil, of: room)
        #expect(first.link.url().absoluteString == "https://embr.midgarcorp.cc/videos/2345678901" && first.title == "Streamer")
    }

    @Test func aPastedLinkIsFollowedWithTheWordsItCarries() throws {
        var field = PastedLink()
        let arrived = field.arrived(in: "https://embr.midgarcorp.cc/xqc?c=Ville:KEKW%20look")
        let found = try #require(arrived)
        #expect(found.page == .channel("xqc"))
        #expect(found.lines.map(\.text) == ["KEKW look"])
    }

    @Test func anAddressBeingTypedWaitsForTheSearchKey() {
        var field = PastedLink()
        let address = "twitch.tv/xqcow"
        for end in 1...address.count {
            let arrived = field.arrived(in: String(address.prefix(end)))
            #expect(arrived == nil)
        }
        #expect(PastedLink.Found(address)?.page == .channel("xqcow"))
    }

    @Test(arguments: ["xqc", "counter strike 2", "https://example.com/xqc", "a.b", "someone said twitch.tv/xqc"])
    func wordsAndOtherAddressesAreSearchedFor(text: String) {
        var field = PastedLink()
        let arrived = field.arrived(in: text)
        #expect(arrived == nil)
        #expect(PastedLink.Found(text) == nil)
    }

    @Test func theChannelStripOffersShare() {
        let info = StreamInfoView()
        var shared = 0
        info.onShare = { _ in shared += 1 }
        func button(in view: UIView) -> UIButton? {
            if view.accessibilityIdentifier == "channel.share" { return view as? UIButton }
            return view.subviews.lazy.compactMap { button(in: $0) }.first
        }
        button(in: info)?.sendActions(for: .touchUpInside)
        #expect(shared == 1)
    }

    /// The address of a moment weighed as much as the page's width, and pushed the card, the emotes and Share past both edges.
    @Test func aLongAddressIsCutBeforeThePageLosesItsMargins() throws {
        let recording = RunningRecording(id: "2345678901", createdAt: Date(timeIntervalSince1970: 0))
        let moment = SharePage.recording(
            recording, at: 3_723.4, title: "Ranked all night", artwork: URL(string: "https://static-cdn.jtvnw.net/x.jpg"),
            of: SharePage.Room(id: "1", login: "streamer", name: "Streamer"))
        let page = ShareComposerViewController(page: moment)
        page.view.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        page.view.layoutIfNeeded()
        let column = try #require(page.view.descendants(of: UIStackView.self).first)
        #expect(column.frame.minX == 16 && column.frame.width == 343, "\(column.frame)")
        let address = try #require(page.view.descendants(of: UILabel.self).first { $0.text?.hasPrefix(SharedLink.host) == true })
        #expect(address.intrinsicContentSize.width > address.bounds.width && address.convert(address.bounds, to: column).maxX <= 343 - 14)
    }

    /// The line as the friend will see it stands over the fields, so each row it wrapped onto pushed them behind the keyboard.
    @Test func whatIsWrittenStaysInViewWhileItGrows() throws {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        let host = UIViewController(), page = ShareComposerViewController(page: .clip(clip(url: nil)))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.addChild(page)
        host.view.addSubview(page.view)
        page.didMove(toParent: host)
        page.view.frame = CGRect(x: 0, y: 0, width: 375, height: 320)
        page.view.layoutIfNeeded()
        let fields = page.view.descendants(of: UITextField.self), scroll = try #require(page.view.descendants(of: UIScrollView.self).first)
        try #require(fields.count == 2 && fields[0].becomeFirstResponder())
        page.write("he walks into the boss room", signed: "Mika")
        page.view.layoutIfNeeded()
        let resting = scroll.contentOffset.y
        page.write("he walks into the boss room with no potions, no shield, one heart left and all of chat yelling stop", signed: "Mika")
        page.view.layoutIfNeeded()
        #expect(scroll.contentOffset.y > resting, "\(resting) then \(scroll.contentOffset.y) of \(scroll.contentSize.height)")
        for field in fields {
            let place = field.convert(field.bounds, to: page.view)
            #expect(place.minY >= scroll.frame.minY && place.maxY <= scroll.frame.maxY, "\(place) in \(scroll.frame)")
        }
    }

    @Test func aSharedLineIsDrawnAsChatWithItsWriterOrSomeone() throws {
        let line = try #require(SharedLine(name: "Ville", text: "KEKW he said it"))
        #expect(line.message(at: 0).author.displayName == "Ville")
        let unsigned = try #require(SharedLine(name: nil, text: "KEKW"))
        #expect(!unsigned.message(at: 1).author.displayName.isEmpty)
    }
}
