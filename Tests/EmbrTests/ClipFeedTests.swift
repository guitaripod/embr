import EmbrCore
import Foundation
import GRDB
import Testing
import UIKit

@testable import Embr

struct ClipFeedTests {
    private static func clip(_ id: String, thumbnail: String? = nil) -> Clip {
        Clip(
            id: id,
            broadcasterID: "1",
            broadcasterName: "Someone",
            creatorName: "clipper",
            title: "A clip",
            viewCount: 10,
            createdAt: Date(timeIntervalSince1970: 0),
            thumbnailURL: thumbnail.flatMap(URL.init(string:))
        )
    }

    @Test func concurrentRequestsForOneClipShareOneLookup() async {
        let calls = LockedBox(0)
        let cache = ClipSourceCache { slug in
            calls.value += 1
            try await Task.sleep(nanoseconds: 50_000_000)
            return URL(string: "https://example.com/\(slug).mp4")!
        }
        let clip = Self.clip("Bright")
        async let first = cache.url(for: clip)
        async let second = cache.url(for: clip)
        let urls = await [first, second]
        #expect(urls.allSatisfy { $0?.absoluteString == "https://example.com/Bright.mp4" })
        #expect(calls.value == 1)
        _ = await cache.url(for: clip)
        #expect(calls.value == 1)
    }

    @Test func anUnresolvedClipFallsBackToTheMP4BesideItsThumbnail() async {
        let cache = ClipSourceCache { _ in throw URLError(.badServerResponse) }
        let clip = Self.clip("Calm", thumbnail: "https://clips-media-assets2.twitch.tv/AT-cm%7C123-preview-480x272.jpg")
        let url = await cache.url(for: clip)
        #expect(url?.absoluteString == "https://clips-media-assets2.twitch.tv/AT-cm%7C123.mp4")
    }

    @Test func aClipWithNoSourceAtAllIsNil() async {
        let cache = ClipSourceCache { _ in throw URLError(.badServerResponse) }
        #expect(await cache.url(for: Self.clip("Gone")) == nil)
    }

    @Test func forgettingAClipResolvesItAgain() async {
        let calls = LockedBox(0)
        let cache = ClipSourceCache { slug in
            calls.value += 1
            return URL(string: "https://example.com/\(slug)-\(calls.value).mp4")!
        }
        let clip = Self.clip("Swift")
        _ = await cache.url(for: clip)
        await cache.forget(clip.id)
        let again = await cache.url(for: clip)
        #expect(again?.absoluteString == "https://example.com/Swift-2.mp4")
    }

    @Test func aResolvedClipIsLookedUpAgainOnceItsSignedLinkHasAged() async {
        let calls = LockedBox(0)
        let clock = LockedBox(Date(timeIntervalSince1970: 0))
        let cache = ClipSourceCache(
            resolve: { slug in
                calls.value += 1
                return URL(string: "https://example.com/\(slug)-\(calls.value).mp4")!
            },
            now: { clock.value })
        let clip = Self.clip("Aged")
        _ = await cache.url(for: clip)
        clock.value = Date(timeIntervalSince1970: ClipSourceCache.lifetime - 1)
        #expect(await cache.url(for: clip)?.absoluteString == "https://example.com/Aged-1.mp4")
        clock.value = Date(timeIntervalSince1970: ClipSourceCache.lifetime + 1)
        #expect(await cache.url(for: clip)?.absoluteString == "https://example.com/Aged-2.mp4")
        #expect(calls.value == 2)
    }

    @Test func reportedClipsLeaveEveryList() throws {
        let defaults = try #require(UserDefaults(suiteName: "ClipFeedTests.hidden.\(UUID().uuidString)"))
        let hidden = HiddenClips(defaults: defaults)
        hidden.hide("b")
        hidden.hide("b")
        let visible = hidden.visible([Self.clip("a"), Self.clip("b"), Self.clip("c")])
        #expect(visible.map(\.id) == ["a", "c"])
        #expect(hidden.ids == ["b"])
    }

    @Test func clipTimeReadsAsMinutesAndSeconds() {
        #expect(ClipTime.string(0) == "0:00")
        #expect(ClipTime.string(9) == "0:09")
        #expect(ClipTime.string(65) == "1:05")
        #expect(ClipTime.string(600) == "10:00")
        #expect(ClipTime.string(3600) == "1:00:00")
        #expect(ClipTime.string(3665) == "1:01:05")
    }

    @Test func everyTabletSizeGetsASixteenByNineCarouselCard() {
        let sizes = [
            CGSize(width: 1366, height: 1024),
            CGSize(width: 1024, height: 1366),
            CGSize(width: 1194, height: 834),
            CGSize(width: 834, height: 1194),
            CGSize(width: 1133, height: 744),
            CGSize(width: 744, height: 1133),
            CGSize(width: 820, height: 1180),
            CGSize(width: 700, height: 700),
        ]
        for size in sizes {
            let metrics = ClipFeedMetrics(bounds: size, tablet: true)
            #expect(metrics.isCarousel, "\(size) is a tablet window")
            #expect(abs(metrics.cardSize.width / metrics.cardSize.height - 16.0 / 9.0) < 0.001)
            #expect(metrics.cardSize.width <= ClipFeedMetrics.maximumCardWidth + 0.001)
            #expect(metrics.cardSize.height <= size.height - ClipFeedMetrics.verticalClearance + 0.001)
            #expect(metrics.leadingInset >= ClipFeedMetrics.minimumSideInset - 0.001)
            #expect(metrics.trailingInset >= ClipFeedMetrics.minimumSideInset - 0.001)
            #expect(metrics.spacing == ClipFeedMetrics.cardSpacing)
            #expect(metrics.topInset >= 0)
            #expect(metrics.step == metrics.cardSize.width + metrics.spacing)
            #expect(abs(metrics.leadingInset + metrics.cardSize.width / 2 - size.width / 2) < 0.001)
        }
    }

    @Test func narrowWindowsKeepTheVerticalFeed() {
        #expect(!ClipFeedMetrics(bounds: CGSize(width: 390, height: 844), tablet: false).isCarousel)
        #expect(!ClipFeedMetrics(bounds: CGSize(width: 600, height: 800), tablet: true).isCarousel)
        #expect(!ClipFeedMetrics(bounds: CGSize(width: 640, height: 1200), tablet: true).isCarousel)
    }

    /// A phone on its side is a stage: the clip is horizontal, the window is horizontal, and the
    /// picture takes the whole safe height instead of floating in a band of black.
    @Test func aSidewaysWindowMakesTheClipTheStage() {
        let insets = UIEdgeInsets(top: 0, left: 44, bottom: 21, right: 44)
        let phone = ClipFeedMetrics(bounds: CGSize(width: 812, height: 375), safeInsets: insets, tablet: false)
        #expect(phone.isCarousel)
        #expect(phone.isStage)
        #expect(abs(phone.cardSize.width / phone.cardSize.height - 16.0 / 9.0) < 0.001)
        #expect(abs(phone.cardSize.height - 354) < 0.001, "the picture fills the safe height")
        #expect(abs(phone.cardSize.width - 629.33) < 1, "16:9 inside 724 points of safe width")
        #expect(phone.leadingInset > 90)
        #expect(phone.trailingInset > 90)
        #expect(phone.topInset == 0)
        #expect(!ClipFeedMetrics(bounds: CGSize(width: 500, height: 700), tablet: false).isCarousel)
        #expect(!ClipFeedMetrics(bounds: CGSize(width: 1180, height: 820), tablet: true).isStage)
    }

    @Test func aSidewaysWindowWithNoInsetsStillCapsAtSixteenByNine() {
        let wide = ClipFeedMetrics(bounds: CGSize(width: 1000, height: 400), tablet: false)
        #expect(wide.isStage)
        #expect(abs(wide.cardSize.width - 711.11) < 1)
        #expect(wide.leadingInset > 140)
        #expect(wide.trailingInset > 140)
    }

    @Test func theCardCentresInTheSafeAreaWhenTheTwoSidesDiffer() {
        let insets = UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 84)
        let duo = ClipFeedMetrics(bounds: CGSize(width: 951, height: 669), safeInsets: insets, tablet: true)
        #expect(duo.isCarousel)
        #expect(!duo.isStage)
        #expect(duo.leadingInset + duo.cardSize.width <= 951 - 84)
        #expect(abs(duo.leadingInset + duo.cardSize.width / 2 - 433.5) < 0.001)
        #expect(abs(duo.leadingInset + duo.cardSize.width + duo.trailingInset - 951) < 0.001)
        #expect(abs(duo.safeCenterX - 433.5) < 0.001)
        #expect(duo.offset(for: 4) == 4 * duo.step)
        let outer = ClipFeedMetrics(bounds: CGSize(width: 678, height: 466), safeInsets: insets, tablet: false)
        #expect(outer.isStage)
        #expect(outer.leadingInset + outer.cardSize.width <= 678 - 84)
        #expect(abs(outer.trailingInset - 84) < 0.001)
    }

    @Test func carouselOffsetsRoundTripBetweenClips() {
        let metrics = ClipFeedMetrics(bounds: CGSize(width: 1366, height: 1024), tablet: true)
        #expect(metrics.cardSize == CGSize(width: 1120, height: 630))
        #expect(metrics.leadingInset == 123)
        #expect(metrics.trailingInset == 123)
        #expect(metrics.offset(for: 0) == 0)
        #expect(metrics.offset(for: 3) == 3420)
        for index in 0..<20 {
            #expect(metrics.index(for: metrics.offset(for: index)) == index)
        }
        #expect(metrics.index(for: 500) == 0)
        #expect(metrics.index(for: 570) == 1)
        #expect(metrics.index(for: 1120) == 1)
        #expect(metrics.index(for: 1160) == 1)
    }
}

@MainActor
struct ClipPlayerWindowTests {
    private static func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "ClipFeedTests.window.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    @Test func theRateIsKeptBetweenHalfAndDoubleAndRemembered() throws {
        try Self.withDefaults { defaults in
            let window = ClipPlayerWindow(defaults: defaults)
            #expect(window.rate == 1)
            window.setRate(0.1)
            #expect(window.rate == 0.5)
            window.setRate(4)
            #expect(window.rate == 2)
            window.setRate(1.5)
            #expect(window.rate == 1.5)
            #expect(ClipPlayerWindow(defaults: defaults).rate == 1.5)
        }
    }

    @Test func playersMadeLaterTakeTheRate() throws {
        try Self.withDefaults { defaults in
            let window = ClipPlayerWindow(defaults: defaults)
            window.setRate(1.5)
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("clip-feed-test.mp4")
            let player = window.player(for: "Calm", url: url)
            #expect(player.defaultRate == 1.5)
            #expect(window.existingPlayer(for: "Calm") === player)
            window.setRate(2)
            #expect(player.defaultRate == 2)
            window.tearDown()
        }
    }

    @Test func thePlayerRemembersEverySetting() throws {
        try Self.withDefaults { defaults in
            let window = ClipPlayerWindow(defaults: defaults)
            #expect(window.endBehavior == .loop)
            #expect(window.skipInterval == 10)
            #expect(window.holdRate == 2)
            #expect(window.autoHide == .afterFourSeconds)
            #expect(!window.isMuted)
            window.setEndBehavior(.next)
            window.setSkipInterval(15)
            window.setHoldRate(3)
            window.setAutoHide(.never)
            window.setMuted(true)
            window.setRate(0.75)
            let again = ClipPlayerWindow(defaults: defaults)
            #expect(again.endBehavior == .next)
            #expect(again.skipInterval == 15)
            #expect(again.holdRate == 3)
            #expect(again.autoHide == .never)
            #expect(again.isMuted)
            #expect(again.rate == 0.75)
            #expect(again.autoHide.delay == nil)
            #expect(ClipPlayerWindow.rates == [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2])
        }
    }

    @Test func anUnsupportedSkipIntervalSnapsToTheNearestChoice() throws {
        try Self.withDefaults { defaults in
            let window = ClipPlayerWindow(defaults: defaults)
            window.setSkipInterval(12)
            #expect(window.skipInterval == 10)
            window.setSkipInterval(28)
            #expect(window.skipInterval == 30)
            window.setSkipInterval(1)
            #expect(window.skipInterval == 5)
        }
    }

    @Test func anUnsupportedHoldRateSnapsToTheNearestChoice() throws {
        try Self.withDefaults { defaults in
            let window = ClipPlayerWindow(defaults: defaults)
            window.setHoldRate(1)
            #expect(window.holdRate == 1.5)
            window.setHoldRate(2.4)
            #expect(window.holdRate == 2)
            window.setHoldRate(4)
            #expect(window.holdRate == 3)
        }
    }

    @Test func holdingChangesThePlaybackRateTemporarily() throws {
        try Self.withDefaults { defaults in
            let window = ClipPlayerWindow(defaults: defaults)
            window.setRate(1.5)
            window.setHoldRate(3)
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("clip-feed-hold.mp4")
            let player = window.player(for: "Calm", url: url)
            window.beginHold()
            #expect(player.defaultRate == 3)
            #expect(window.rate == 1.5)
            window.setRate(0.5)
            #expect(player.defaultRate == 3)
            window.endHold()
            #expect(player.defaultRate == 0.5)
            #expect(ClipPlayerWindow(defaults: defaults).rate == 0.5)
            window.tearDown()
        }
    }
}

@MainActor
struct ClipFeedCellTests {
    private final class Recorder: ClipFeedCellDelegate {
        var taps: [String] = []
        func clipCellDidTogglePlayback(_ cell: ClipFeedCell) { taps.append("toggle") }
        func clipCellDidTapShare(_ cell: ClipFeedCell, clip: Clip) { taps.append("share \(clip.id)") }
        func clipCellDidTapMore(_ cell: ClipFeedCell, clip: Clip) { taps.append("more \(clip.id)") }
        func clipCellDidTapSave(_ cell: ClipFeedCell, clip: Clip) { taps.append("save \(clip.id)") }
        func clipCellDidRequestRetry(_ cell: ClipFeedCell, clip: Clip) { taps.append("retry") }
        func clipCell(_ cell: ClipFeedCell, didScrubTo fraction: Double, clip: Clip, commit: Bool) {}
        func clipCell(_ cell: ClipFeedCell, skipBy seconds: TimeInterval, clip: Clip) { taps.append("skip \(Int(seconds))") }
        func clipCellDidBeginHold(_ cell: ClipFeedCell, clip: Clip) { taps.append("hold") }
        func clipCellDidEndHold(_ cell: ClipFeedCell, clip: Clip) { taps.append("release") }
        func clipCell(_ cell: ClipFeedCell, scrollBy direction: UIAccessibilityScrollDirection) -> Bool { false }
        func clipCell(_ cell: ClipFeedCell, didChangeChrome visible: Bool) {}
        func clipCell(_ cell: ClipFeedCell, didOpenChannel link: ClipChannelLink) { taps.append("channel \(link.login)") }
    }

    private static func clip() -> Clip {
        Clip(id: "Calm", broadcasterID: "1", broadcasterName: "Someone", creatorName: "clipper", title: "A clip", viewCount: 10, createdAt: Date(timeIntervalSince1970: 0), thumbnailURL: nil)
    }

    @Test func tappingSaveShareAndMoreReachesTheFeed() throws {
        let cell = ClipFeedCell(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let recorder = Recorder()
        cell.delegate = recorder
        cell.configure(with: Self.clip(), images: ImageLoader.shared, hidesTitle: false)
        let rail = cell.contentView.descendants(of: ClipRailButton.self)
        try #require(rail.count == 3)
        rail[0].sendActions(for: .touchUpInside)
        rail[1].sendActions(for: .touchUpInside)
        #expect(rail[2].accessibilityActivate())
        #expect(recorder.taps == ["save Calm", "share Calm", "more Calm"])
    }

    @Test func chromeHidesAndComesBack() throws {
        let cell = ClipFeedCell(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        cell.configure(with: Self.clip(), images: ImageLoader.shared, hidesTitle: false)
        cell.layoutIfNeeded()
        let title = try #require(cell.contentView.descendants(of: UILabel.self).first { $0.text == "A clip" })
        #expect(Self.effectiveAlpha(of: title) == 1)
        cell.setChromeVisible(false, animated: false)
        #expect(Self.effectiveAlpha(of: title) == 0)
        cell.showChromeTemporarily()
        #expect(Self.effectiveAlpha(of: title) == 1)
    }

    @Test func theRetryButtonTakesATap() throws {
        let cell = ClipFeedCell(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let recorder = Recorder()
        cell.delegate = recorder
        cell.configure(with: Self.clip(), images: ImageLoader.shared, hidesTitle: false)
        cell.showError(true)
        let retry = try #require(cell.contentView.descendants(of: UIButton.self).first { $0.configuration?.title == "Try Again" })
        #expect(retry.actions(forTarget: cell, forControlEvent: .touchUpInside)?.isEmpty == false)
        retry.sendActions(for: .touchUpInside)
        #expect(recorder.taps == ["retry"])
    }

    @Test func progressShowsTheClipPositionToVoiceOver() throws {
        let cell = ClipFeedCell(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        cell.configure(with: Self.clip(), images: ImageLoader.shared, hidesTitle: false)
        cell.setProgress(0.4, current: 12, duration: 30)
        #expect(cell.accessibilityValue == "0:12 of 0:30")
    }

    @Test func anErrorCardKeepsItsMarginsOnAPhoneAndACard() throws {
        for (size, card) in [(CGSize(width: 390, height: 844), false), (CGSize(width: 960, height: 540), true)] {
            let cell = ClipFeedCell(frame: CGRect(origin: .zero, size: size))
            cell.setCard(card)
            cell.configure(with: Self.clip(), images: ImageLoader.shared, hidesTitle: false)
            cell.showError(true)
            cell.layoutIfNeeded()
            let retry = try #require(cell.contentView.descendants(of: UIButton.self).first { $0.configuration?.title == "Try Again" })
            let errorCard = try #require(retry.superview?.superview)
            let cardFrame = errorCard.convert(errorCard.bounds, to: cell.contentView)
            #expect(cardFrame.minX >= 23.5)
            #expect(cardFrame.maxX <= size.width - 23.5)
            let elapsed = try #require(cell.contentView.descendants(of: UILabel.self).first { $0.text == "0:00" })
            let timeFrame = elapsed.convert(elapsed.bounds, to: cell.contentView)
            #expect(timeFrame.minX >= 15.5)
        }
    }

    @Test func aCardPutsItsRailAgainstTheRightEdge() throws {
        let cell = ClipFeedCell(frame: CGRect(x: 0, y: 0, width: 960, height: 540))
        cell.setCard(true)
        cell.configure(with: Self.clip(), images: ImageLoader.shared, hidesTitle: false)
        cell.layoutIfNeeded()
        let rail = try #require(cell.contentView.descendants(of: ClipRailButton.self).first { $0.accessibilityLabel == "Share" })
        let frame = rail.convert(rail.bounds, to: cell.contentView)
        #expect(frame.maxX > 860, "share button at \(frame) in \(cell.contentView.bounds)")
        #expect(frame.width <= 96.5, "rail is \(frame.width) wide")
    }

    @Test func aCarouselCardIsRoundedAndDimsOffCentre() throws {
        let cell = ClipFeedCell(frame: CGRect(x: 0, y: 0, width: 960, height: 540))
        cell.configure(with: Self.clip(), images: ImageLoader.shared, hidesTitle: false)
        cell.setCard(true)
        let title = try #require(cell.contentView.descendants(of: UILabel.self).first { $0.text == "A clip" })
        #expect(cell.isCard)
        #expect(cell.contentView.layer.cornerRadius == ClipFeedCell.cardCornerRadius)
        #expect(title.numberOfLines == 2)
        cell.layoutIfNeeded()
        #expect(cell.layer.shadowPath != nil)
        cell.setCarouselDistance(1)
        #expect(cell.contentView.alpha < 1)
        cell.setCard(false)
        #expect(!cell.isCard)
        #expect(cell.contentView.layer.cornerRadius == 0)
        #expect(cell.contentView.alpha == 1)
        #expect(title.numberOfLines == 3)
    }

    @Test func thePageTakesItsPlaybackOptionsAndRailActions() throws {
        let cell = ClipFeedCell(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        cell.configure(with: Self.clip(), images: ImageLoader.shared, hidesTitle: false)
        cell.setPlaybackOptions(skip: 15, holdRate: 3, autoHideDelay: nil)
        #expect(cell.skipInterval == 15)
        #expect(cell.holdRate == 3)
        #expect(cell.autoHideDelay == nil)
        #expect(cell.accessibilityHint?.contains("15 seconds") == true)
        cell.setRail(showsShare: true, showsMore: false)
        let rail = cell.contentView.descendants(of: ClipRailButton.self)
        #expect(rail.count == 3)
        #expect(rail[0].isHidden == false)
        #expect(rail[1].isHidden == false)
        #expect(rail[2].isHidden == true)
        cell.setRail(showsShare: false, showsMore: false)
        #expect(rail.allSatisfy { $0.isHidden })
        cell.layoutIfNeeded()
        let title = try #require(cell.contentView.descendants(of: UILabel.self).first { $0.text == "A clip" })
        let frame = title.convert(title.bounds, to: cell.contentView)
        #expect(frame.maxX > 390 - 24)
    }

    private static func effectiveAlpha(of view: UIView) -> CGFloat {
        var alpha: CGFloat = 1
        var current: UIView? = view
        while let view = current {
            alpha *= view.alpha
            current = view.superview
        }
        return alpha
    }
}

@MainActor
struct ClipFeedChromeTests {
    private static func clip(_ id: String) -> Clip {
        Clip(
            id: id,
            broadcasterID: "1",
            broadcasterName: "Someone",
            creatorName: "clipper",
            title: "A clip",
            viewCount: 10,
            createdAt: Date(timeIntervalSince1970: 0),
            thumbnailURL: nil
        )
    }

    private static func feed(room: Bool = false) -> ClipFeedViewController {
        let suite = "ClipFeedTests.chrome.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let chrome = room
            ? ClipRoomChrome(mode: .fresh, freshness: "1,030 still to catch up on", onMode: { _ in }, onExit: {}, trailer: nil)
            : nil
        return ClipFeedViewController(
            clips: [clip("Calm"), clip("Bright")],
            startIndex: 0,
            pager: nil,
            sources: ClipSourceCache { _ in throw URLError(.badServerResponse) },
            hidden: HiddenClips(defaults: defaults),
            room: chrome
        )
    }

    private static func frame(of view: UIView, in host: UIView) -> CGRect {
        view.convert(view.bounds, to: host)
    }

    @Test func theTopBarButtonsCarryRealTapActions() throws {
        let feed = Self.feed()
        feed.loadViewIfNeeded()
        let buttons = feed.view.descendants(of: UIButton.self)
        let close = try #require(buttons.first { $0.accessibilityLabel == "Close" })
        let mute = try #require(buttons.first { $0.accessibilityLabel == "Mute" || $0.accessibilityLabel == "Unmute" })
        let more = try #require(buttons.first { $0.accessibilityLabel == "More Options" })
        #expect(close.actions(forTarget: feed, forControlEvent: .touchUpInside)?.isEmpty == false)
        #expect(mute.actions(forTarget: feed, forControlEvent: .touchUpInside)?.isEmpty == false)
        #expect(more.menu != nil)
        #expect(more.showsMenuAsPrimaryAction)
    }

    @Test func aTabletWindowLaysTheFeedOutAsAHorizontalCarousel() throws {
        let feed = Self.feed()
        feed.loadViewIfNeeded()
        feed.view.frame = CGRect(x: 0, y: 0, width: 1366, height: 1024)
        feed.view.setNeedsLayout()
        feed.view.layoutIfNeeded()
        let collection = try #require(feed.view.descendants(of: UICollectionView.self).first)
        let flow = try #require(collection.collectionViewLayout as? UICollectionViewFlowLayout)
        #expect(flow.scrollDirection == .horizontal)
        #expect(abs(flow.itemSize.width - 1120) < 0.5)
        #expect(abs(flow.itemSize.height - 630) < 0.5)
        #expect(!collection.isPagingEnabled)
        let close = try #require(feed.view.descendants(of: UIButton.self).first { $0.accessibilityLabel == "Close" })
        let more = try #require(feed.view.descendants(of: UIButton.self).first { $0.accessibilityLabel == "More Options" })
        #expect(abs(close.frame.minX - 12) < 1)
        #expect(abs(more.frame.maxX - (1366 - 12)) < 1)
        let cell = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)) as? ClipFeedCell)
        let share = try #require(cell.contentView.descendants(of: ClipRailButton.self).first { $0.accessibilityLabel == "Share" })
        let railFrame = share.convert(share.bounds, to: cell.contentView)
        #expect(railFrame.maxX > cell.contentView.bounds.width - 60, "share at \(railFrame) in \(cell.contentView.bounds)")
    }

    @Test func aPhoneWindowKeepsTheVerticalFeed() throws {
        let feed = Self.feed()
        feed.loadViewIfNeeded()
        feed.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        feed.view.setNeedsLayout()
        feed.view.layoutIfNeeded()
        let collection = try #require(feed.view.descendants(of: UICollectionView.self).first)
        let flow = try #require(collection.collectionViewLayout as? UICollectionViewFlowLayout)
        #expect(flow.scrollDirection == .vertical)
        #expect(flow.itemSize == CGSize(width: 390, height: 844))
        #expect(collection.isPagingEnabled)
    }

    @Test(arguments: [375, 402, 440]) func aPhoneKeepsAClipsWordsAndButtonsInsideItsEdges(width: Double) throws {
        let feed = Self.feed()
        feed.loadViewIfNeeded()
        feed.view.frame = CGRect(x: 0, y: 0, width: width, height: 844)
        feed.view.setNeedsLayout()
        feed.view.layoutIfNeeded()
        let collection = try #require(feed.view.descendants(of: UICollectionView.self).first)
        let cell = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)) as? ClipFeedCell)
        cell.layoutIfNeeded()
        let title = try #require(cell.contentView.descendants(of: UILabel.self).first { $0.text == "A clip" })
        let share = try #require(cell.contentView.descendants(of: ClipRailButton.self).first { $0.accessibilityLabel == "Share" })
        #expect(abs(Self.frame(of: title, in: cell.contentView).minX - 16) < 0.5)
        #expect(abs(Self.frame(of: share, in: cell.contentView).maxX - (width - 16)) < 0.5)
    }

    @Test func aRoomPageOpensItsChannelAndSaysWhenItIsLive() throws {
        let feed = Self.feed()
        let opened = LockedBox<[String]>([])
        feed.channelLink = { clip in
            ClipChannelLink(id: clip.broadcasterID, login: "someone", name: clip.broadcasterName, isLive: clip.id == "Calm")
        }
        feed.onOpenChannel = { opened.value.append($0.login) }
        feed.loadViewIfNeeded()
        feed.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        feed.view.layoutIfNeeded()
        let collection = try #require(feed.view.descendants(of: UICollectionView.self).first)
        let cell = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)) as? ClipFeedCell)
        let name = try #require(cell.contentView.descendants(of: ClipChannelButton.self).first)
        let badge = try #require(cell.contentView.descendants(of: LiveBadgeView.self).first)
        #expect(name.isUserInteractionEnabled)
        #expect(!badge.isHidden)
        #expect(cell.accessibilityCustomActions?.first?.name == "Open Channel")
        name.sendActions(for: .touchUpInside)
        #expect(opened.value == ["someone"])
        let size = name.bounds.size
        #expect(name.point(inside: CGPoint(x: size.width / 2, y: size.height / 2 - 20), with: nil))
    }

    @Test func aPageWithNoChannelLinkShowsTheNameAlone() throws {
        let feed = Self.feed()
        feed.loadViewIfNeeded()
        feed.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        feed.view.layoutIfNeeded()
        let collection = try #require(feed.view.descendants(of: UICollectionView.self).first)
        let cell = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)) as? ClipFeedCell)
        let name = try #require(cell.contentView.descendants(of: ClipChannelButton.self).first)
        #expect(!name.isUserInteractionEnabled)
        #expect(name.configuration?.title == "Someone")
        #expect(cell.contentView.descendants(of: LiveBadgeView.self).first?.isHidden == true)
        #expect(cell.accessibilityCustomActions?.contains { $0.name == "Open Channel" } == false)
    }

    @Test func tappingMuteFlipsItsLabelBothWays() throws {
        let feed = Self.feed()
        feed.loadViewIfNeeded()
        let mute = try #require(feed.view.descendants(of: UIButton.self).first {
            $0.accessibilityLabel == "Mute" || $0.accessibilityLabel == "Unmute"
        })
        let wasMuted = mute.accessibilityLabel == "Unmute"
        if wasMuted { mute.sendActions(for: .touchUpInside) }
        #expect(mute.accessibilityLabel == "Mute")
        mute.sendActions(for: .touchUpInside)
        #expect(mute.accessibilityLabel == "Unmute")
        mute.sendActions(for: .touchUpInside)
        #expect(mute.accessibilityLabel == "Mute")
        if wasMuted { mute.sendActions(for: .touchUpInside) }
    }

    @Test func aLandscapeRoomPutsItsControlsInBottomCornerClusters() throws {
        let feed = Self.feed(room: true)
        feed.loadViewIfNeeded()
        feed.view.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        feed.view.setNeedsLayout()
        feed.view.layoutIfNeeded()
        let host = feed.view!
        let exit = Self.frame(of: feed.exitButton, in: host)
        let order = Self.frame(of: feed.orderControl, in: host)
        let speed = Self.frame(of: feed.speedButton, in: host)
        let mute = Self.frame(of: feed.muteButton, in: host)
        let share = Self.frame(of: feed.shareButton, in: host)
        let more = Self.frame(of: feed.moreButton, in: host)
        let title = Self.frame(of: feed.titleLabel, in: host)
        #expect(!feed.exitButton.isHidden)
        #expect(!feed.orderControl.isHidden)
        #expect(!feed.speedButton.isHidden)
        #expect(!feed.muteButton.isHidden)
        #expect(!feed.shareButton.isHidden)
        #expect(!feed.moreButton.isHidden)
        #expect(feed.playerSettingsButton.isHidden)
        #expect(exit.minX >= 15 && exit.minX <= 17)
        #expect(exit.midY > 669 * 0.8)
        #expect(order.minX > exit.maxX)
        #expect(abs(order.midY - exit.midY) < 1)
        #expect(more.maxX <= 951 - 15)
        #expect(speed.minX > 951 / 2)
        #expect(speed.maxX <= mute.minX)
        #expect(mute.maxX <= share.minX)
        #expect(share.maxX <= more.minX)
        #expect(abs(speed.midY - exit.midY) < 1)
        #expect(title.midY < 80)
        let collection = try #require(host.descendants(of: UICollectionView.self).first)
        let cell = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)) as? ClipFeedCell)
        let rail = cell.contentView.descendants(of: ClipRailButton.self)
        #expect(rail.isEmpty)
    }

    @Test func aRoomPutsTheFeedInAtItsFullSize() throws {
        let room = UIView(frame: CGRect(x: 0, y: 0, width: 912, height: 420))
        let window = UIWindow(frame: room.frame)
        window.addSubview(room)
        let feed = Self.feed(room: true)
        ClipsViewController.fill(room, with: feed.view)
        #expect(feed.view.frame == room.bounds)
        room.frame = CGRect(x: 0, y: 0, width: 420, height: 912)
        #expect(feed.view.frame == room.bounds)
    }

    @Test func aPortraitRoomPutsSpeedAndSettingsFlankingTheOrderControl() throws {
        let feed = Self.feed(room: true)
        feed.loadViewIfNeeded()
        feed.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        feed.view.setNeedsLayout()
        feed.view.layoutIfNeeded()
        let host = feed.view!
        let exit = Self.frame(of: feed.exitButton, in: host)
        let order = Self.frame(of: feed.orderControl, in: host)
        let speed = Self.frame(of: feed.speedButton, in: host)
        let settings = Self.frame(of: feed.playerSettingsButton, in: host)
        #expect(exit.minY < 70)
        #expect(feed.shareButton.isHidden)
        #expect(!feed.speedButton.isHidden)
        #expect(!feed.playerSettingsButton.isHidden)
        #expect(speed.minX >= 11 && speed.minX <= 13)
        #expect(settings.maxX <= 390 - 11)
        #expect(speed.maxX <= order.minX)
        #expect(order.maxX <= settings.minX)
        #expect(abs(speed.midY - order.midY) < 1)
        #expect(abs(settings.midY - order.midY) < 1)
        #expect(order.maxY <= 844)
        let collection = try #require(host.descendants(of: UICollectionView.self).first)
        let cell = try #require(collection.cellForItem(at: IndexPath(item: 0, section: 0)) as? ClipFeedCell)
        let rail = cell.contentView.descendants(of: ClipRailButton.self)
        #expect(rail.count == 3)
        #expect(!rail[0].isHidden)
        #expect(!rail[1].isHidden)
        #expect(rail[2].isHidden)
    }

    @Test func theSpeedControlShowsAndChangesTheRate() throws {
        let feed = Self.feed(room: true)
        feed.loadViewIfNeeded()
        feed.players.setRate(1.25)
        feed.updateChromeControls()
        #expect(feed.speedButton.configuration?.title == "1.25×")
        #expect(feed.speedButton.accessibilityValue == "1.25×")
        #expect(feed.speedButton.menu != nil)
        feed.players.setRate(1)
        feed.updateChromeControls()
        #expect(feed.speedButton.configuration?.title == "1×")
    }

    @Test func thePlayerSettingsSheetShowsEveryPreference() throws {
        let suite = "ClipFeedTests.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let players = ClipPlayerWindow(defaults: defaults)
        let settings = ClipPlayerSettingsViewController(players: players)
        settings.loadViewIfNeeded()
        settings.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        settings.view.layoutIfNeeded()
        let collection = try #require(settings.view.descendants(of: UICollectionView.self).first)
        #expect(collection.numberOfSections == 3)
        #expect(collection.numberOfItems(inSection: 0) == 2)
        #expect(collection.numberOfItems(inSection: 1) == 2)
        #expect(collection.numberOfItems(inSection: 2) == 2)
        #expect(settings.navigationItem.rightBarButtonItem != nil)
    }
}

struct ClipStoreTests {
    private static let now = Date(timeIntervalSince1970: 1_700_000_000)

    private static func database() throws -> DatabaseManager {
        DatabaseManager(queue: try DatabaseQueue())
    }

    private static func clip(
        _ id: String,
        broadcasterID: String = "1",
        title: String = "A clip",
        gameID: String = "",
        createdAt: Date,
        thumbnailURL: URL? = nil,
        duration: Double = 0,
        url: URL? = nil
    ) -> Clip {
        Clip(
            id: id,
            broadcasterID: broadcasterID,
            broadcasterName: "Someone \(broadcasterID)",
            creatorName: "clipper",
            title: title,
            gameID: gameID,
            viewCount: 4_321,
            createdAt: createdAt,
            thumbnailURL: thumbnailURL,
            duration: duration,
            url: url
        )
    }

    private static func days(_ count: Double) -> TimeInterval {
        count * 24 * 60 * 60
    }

    @Test func aSavedClipComesBackWithEveryField() async throws {
        let database = try Self.database()
        let clip = Self.clip(
            "EveryField",
            broadcasterID: "19",
            title: "A clip with every field",
            gameID: "509658",
            createdAt: Self.now,
            thumbnailURL: URL(string: "https://clips-media-assets2.twitch.tv/123-preview-480x272.jpg"),
            duration: 27.5,
            url: URL(string: "https://clips.twitch.tv/FancySlug")
        )
        await database.saveClips([clip])
        let pool = await database.clipPool(since: Self.now.addingTimeInterval(-1))
        #expect(pool == [clip])
    }

    @Test func thePoolDropsClipsOlderThanItsWindowAndSortsNewestFirst() async throws {
        let database = try Self.database()
        let old = Self.clip("Old", createdAt: Self.now.addingTimeInterval(-Self.days(40)))
        let middle = Self.clip("Middle", createdAt: Self.now.addingTimeInterval(-Self.days(20)))
        let new = Self.clip("New", createdAt: Self.now.addingTimeInterval(-Self.days(1)))
        await database.saveClips([middle, old, new])
        let pool = await database.clipPool(since: Self.now.addingTimeInterval(-Self.days(30)))
        #expect(pool.map(\.id) == ["New", "Middle"])
    }

    @Test func savingTheSameClipTwiceKeepsOneRow() async throws {
        let database = try Self.database()
        await database.saveClips([Self.clip("Twice", title: "Before", createdAt: Self.now)])
        await database.saveClips([Self.clip("Twice", title: "After", createdAt: Self.now)])
        let pool = await database.clipPool(since: .distantPast)
        #expect(pool.count == 1)
        #expect(pool.first?.title == "After")
    }

    @Test func aPruneDropsTheOldWindowAndTheOldestBeyondTheCap() async throws {
        let database = try Self.database()
        let ancient = Self.clip("Ancient", createdAt: Self.now.addingTimeInterval(-Self.days(100)))
        let oldest = Self.clip("Oldest", createdAt: Self.now.addingTimeInterval(-Self.days(3)))
        let middle = Self.clip("Middle", createdAt: Self.now.addingTimeInterval(-Self.days(2)))
        let newest = Self.clip("Newest", createdAt: Self.now.addingTimeInterval(-Self.days(1)))
        await database.saveClips([ancient, oldest, middle, newest])
        await database.pruneClips(olderThan: Self.now.addingTimeInterval(-Self.days(30)), keepingAtMost: 2)
        let pool = await database.clipPool(since: .distantPast)
        #expect(pool.map(\.id) == ["Newest", "Middle"])
    }

    @Test func aSweepRemembersWhenItRanAndHowFarBackItReached() async throws {
        let database = try Self.database()
        let since = Self.now.addingTimeInterval(-Self.days(7))
        await database.recordClipSweep(broadcasterIDs: ["1", "2"], since: since)
        #expect(await database.clipSweepWindows() == ["1": since, "2": since])
        let dates = await database.clipSweepDates()
        #expect(dates.keys.sorted() == ["1", "2"])
        let sweptAt = try #require(dates["1"])
        #expect(abs(sweptAt.timeIntervalSinceNow) < 60)
    }

    @Test func startingOverClearsThePoolAndTheSweepCalendar() async throws {
        let database = try Self.database()
        await database.saveClips([Self.clip("Gone", createdAt: Self.now)])
        await database.recordClipSweep(broadcasterIDs: ["1"], since: Self.now)
        await database.recordClipSeen(clipID: "Gone", broadcasterID: "1", watched: 1, completed: true)
        await database.clearClipSeen()
        #expect(await database.clipPool(since: .distantPast).isEmpty)
        #expect(await database.clipSweepDates().isEmpty)
        #expect(await database.clipSweepWindows().isEmpty)
        #expect(await database.clipSeenIDs().isEmpty)
    }

    @Test func aClipSeenTwiceKeepsWhenItWasFirstShownAndTheMostOfItWatched() async throws {
        let database = try Self.database()
        await database.recordClipSeen(clipID: "a", broadcasterID: "1", watched: 2, completed: false)
        let first = try #require(await database.clipSeenRecord("a"))
        await database.recordClipSeen(clipID: "a", broadcasterID: "1", watched: 14, completed: true)
        await database.recordClipSeen(clipID: "a", broadcasterID: "1", watched: 3, completed: false)
        let merged = try #require(await database.clipSeenRecord("a"))
        #expect(merged.watched == 14)
        #expect(merged.completed)
        #expect(merged.firstSeen == first.firstSeen)
    }
}
