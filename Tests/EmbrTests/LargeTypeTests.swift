import EmbrCore
import Testing
import UIKit

@testable import Embr

/// What large letters ask of a phone: a name gets the line to itself and what stood beside it goes under it.
@MainActor
@Suite struct LargeTypeTests {
    private nonisolated static let sizes: [UIContentSizeCategory] = [.large, .extraExtraExtraLarge]

    /// A view as wide as asked, in a window whose reader has set letters of `size`. A cell outside a list takes no traits from
    /// around it, so the view is given them itself.
    private static func show(_ view: UIView, width: CGFloat, size: UIContentSizeCategory) throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        let page = UIViewController()
        view.traitOverrides.preferredContentSizeCategory = size
        view.traitOverrides.horizontalSizeClass = .compact
        window.rootViewController = page
        window.isHidden = false
        view.translatesAutoresizingMaskIntoConstraints = false
        page.view.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: page.view.topAnchor), view.leadingAnchor.constraint(equalTo: page.view.leadingAnchor),
            view.widthAnchor.constraint(equalToConstant: width),
        ])
        window.layoutIfNeeded()
        return window
    }

    private static func label(_ text: String, in view: UIView) throws -> UILabel {
        try #require(view.descendants(of: UILabel.self).first { $0.text == text }, "\(text)")
    }

    private static func isWhole(_ label: UILabel) -> Bool {
        label.bounds.width >= label.intrinsicContentSize.width - 0.5
    }

    @Test(arguments: sizes)
    func aPersonsNameHasRoomBesideOrOverTheTimeOfTheirMoment(size: UIContentSizeCategory) throws {
        let store = ActivityStore.sample(), member = try #require(StudioSample.members["sample-copperlark"])
        let moment = try #require(ActivityTimeline.moments(store.entries).first { $0.shape == .person && ActivityFormat.title($0) == "copperlark" })
        let row = ActivityMomentCell(frame: CGRect(x: 0, y: 0, width: 375, height: 120))
        let window = try Self.show(row, width: 375, size: size)
        defer { window.isHidden = true }
        row.show(moment, member: member, look: .studio, now: .now)
        window.layoutIfNeeded()
        let name = try Self.label("copperlark", in: row), time = try Self.label(ActivityMomentCell.time(moment.at, now: .now), in: row)
        #expect(Self.isWhole(name))
        #expect((time.superview === name.superview) == (size == .large))
    }

    @Test(arguments: sizes)
    func aFactsValueEndsTheLineOrStandsUnderItsName(size: UIContentSizeCategory) throws {
        let row = EventFactRow("Zusätzliche Stimmen", "100 Kanalpunkte pro Stimme")
        let window = try Self.show(row, width: 335, size: size)
        defer { window.isHidden = true }
        let name = try Self.label("Zusätzliche Stimmen", in: row), value = try Self.label("100 Kanalpunkte pro Stimme", in: row)
        #expect(Self.isWhole(name))
        #expect((value.frame.minY >= name.frame.maxY) == (size != .large))
        #expect(value.bounds.height >= value.sizeThatFits(CGSize(width: value.bounds.width, height: .greatestFiniteMagnitude)).height - 0.5)
    }

    @Test(arguments: sizes)
    func aResultNamesItsCategoryWhole(size: UIContentSizeCategory) throws {
        let stream = LiveStream(
            id: "1", userID: "1", userLogin: "moss", userName: "MossAndMortar", gameID: "1", gameName: "Art At Dusk", title: "Painting a harbour",
            viewerCount: 41_200, startedAt: Date(timeIntervalSinceNow: -8_050), language: "en", thumbnailURLTemplate: "")
        let channel = ChannelInfo(
            id: "1", broadcasterLogin: "moss", broadcasterName: "MossAndMortar", gameID: "1", gameName: "Art At Dusk", title: "Painting a harbour", language: "en", isLive: true)
        let cell = SearchChannelCell(frame: CGRect(x: 0, y: 0, width: 375, height: 80))
        let window = try Self.show(cell, width: 375, size: size)
        defer { window.isHidden = true }
        cell.configure(with: RankedChannel(channel: channel, stream: stream, match: .exact), query: "moss", alignsWithMargins: false)
        window.layoutIfNeeded()
        #expect(Self.isWhole(try Self.label("Art At Dusk", in: cell)))
    }

    /// Five numbers side by side leave "Verschenkt" 58 points of a small phone, where large letters need 75.
    @Test(arguments: sizes)
    func aChannelsTotalsTakeTwoLinesInLargeLetters(size: UIContentSizeCategory) throws {
        let row = ActivityTotalsRow()
        let tiles = zip([7, 2, 10, 750, 312], ["Follower", "Abos", "Verschenkt", "Bits", "Raider"]).map { ActivityTotalTile(value: $0, word: $1, tint: .white) }
        row.show(tiles)
        let window = try Self.show(row, width: 311, size: size)
        defer { window.isHidden = true }
        row.setNeedsLayout()
        window.layoutIfNeeded()
        #expect(row.arrangedSubviews.count == (size == .large ? 1 : 2))
        #expect(tiles.allSatisfy { $0.wordScale == 1 })
        for tile in tiles {
            #expect(Self.isWhole(try #require(tile.arrangedSubviews.last as? UILabel)))
        }
    }

    /// The art behind a game's name is there at once when it was seen before, and made the banner as tall as itself.
    @Test(arguments: [CGSize(width: 640, height: 360), CGSize(width: 0, height: 0)])
    func theArtBehindAGamesNameNeverSetsTheBannersHeight(art: CGSize) throws {
        let banner = GameBannerCell(frame: CGRect(x: 0, y: 0, width: 343, height: 132))
        var data = GamePageData(category: GameCategory(id: "7", name: "Cozy Hollow", boxArtURLTemplate: ""))
        data.liveStreams = [LiveStream(
            id: "1", userID: "1", userLogin: "moss", userName: "Moss", gameID: "7", gameName: "Cozy Hollow", title: "Farm",
            viewerCount: 41_200, startedAt: .now, language: "en", thumbnailURLTemplate: "https://example.com/{width}x{height}.jpg")]
        banner.configure(with: data, images: SeenPictures(size: art))
        let height = banner.systemLayoutSizeFitting(CGSize(width: 343, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        #expect(height == 132)
    }

    /// Turning an iPad upright takes a page through the width it has beside the sidebar. The header's picture grew with the
    /// page, but its row kept the height of the narrower one, and the name was cut.
    @Test func aCategoryPagesHeaderIsAsTallAsItsPictureAfterAWindowGrows() throws {
        let page = DetailPageView(), hero = DetailHeroView(poster: .cover, aspect: 16 / 9)
        hero.titleLabel.text = "Cozy Hollow"
        page.setHero(hero)
        page.setBlocks([DetailBlock("foot", "1") { UILabel() }])
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        let controller = UIViewController()
        controller.view = page
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        for width in [930.0, 554, 834] {
            window.frame = CGRect(x: 0, y: 0, width: width, height: 1210)
            window.layoutIfNeeded()
        }
        #expect(abs(hero.backdrop.bounds.height - (420 + page.safeAreaInsets.top / 2)) < 1)
        #expect(hero.titleLabel.bounds.height >= hero.titleLabel.intrinsicContentSize.height - 0.5)
        #expect(hero.poster.frame.height == 139)
    }

    /// A row's first layout pass squeezed an icon that only hugs to nothing, and the words beside it kept the width they had
    /// then: "Hyper niskie opóźnienie" believed one line was enough and was cut.
    @Test func wordsBesideAnIconTakeTheSecondLineTheyNeed() throws {
        let icon = UIImageView(image: UIImage(systemName: "bolt.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold)))
        icon.keepOwnWidth()
        let words = UILabel()
        words.text = "Hyper niskie opóźnienie"
        words.font = .systemFont(ofSize: 23, weight: .semibold)
        words.numberOfLines = 0
        let column = UIStackView(arrangedSubviews: [words])
        column.axis = .vertical
        column.alignment = .leading
        let row = UIStackView(arrangedSubviews: [icon, column])
        row.alignment = .center
        row.spacing = 14
        let window = try Self.show(row, width: words.intrinsicContentSize.width + 14 + icon.intrinsicContentSize.width - 4, size: .large)
        defer { window.isHidden = true }
        #expect(words.bounds.height >= words.sizeThatFits(CGSize(width: words.bounds.width, height: .greatestFiniteMagnitude)).height - 0.5)
        #expect(words.bounds.height > words.font.lineHeight * 1.5)
    }

    @Test func aRoomsSmallTitleFitsBetweenTheBarsButtonsInLargeLetters() throws {
        guard #available(iOS 26.0, *) else { return }
        let room = UIViewController()
        room.title = "Benachrichtigungen"
        let rooms = RoomNavigationController(rootViewController: room)
        rooms.traitOverrides.preferredContentSizeCategory = .large
        rooms.traitOverrides.horizontalSizeClass = .compact
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 700)
        window.rootViewController = rooms
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        #expect(room.navigationItem.attributedTitle?.uiKit.font == nil)
        rooms.traitOverrides.preferredContentSizeCategory = .extraExtraExtraLarge
        rooms.view.setNeedsLayout()
        window.layoutIfNeeded()
        let title = try #require(room.navigationItem.attributedTitle)
        let letters = try #require(title.uiKit.font)
        #expect(String(title.characters) == "Benachrichtigungen")
        #expect(letters.pointSize < UIFont.preferredFont(forTextStyle: .headline, compatibleWith: rooms.traitCollection).pointSize)
        rooms.traitOverrides.preferredContentSizeCategory = .large
        rooms.view.setNeedsLayout()
        window.layoutIfNeeded()
        #expect(room.navigationItem.attributedTitle?.uiKit.font == nil)
        #expect(room.navigationItem.title == "Benachrichtigungen")
    }

    /// A page in the bar of a phone 375 points wide, read in letters of `size`.
    private static func open(_ page: UIViewController, size: UIContentSizeCategory) throws -> UIWindow {
        let stack = UINavigationController(rootViewController: page)
        stack.navigationBar.prefersLargeTitles = true
        stack.traitOverrides.preferredContentSizeCategory = size
        stack.traitOverrides.horizontalSizeClass = .compact
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        window.rootViewController = stack
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    @Test func aLegalPagesHeadingKeepsItsLongestWordOnOneLine() throws {
        let page = LegalViewController(title: "Nutzungsbedingungen", body: "Embr ist ein unabhängiger Client.")
        let window = try Self.open(page, size: .extraExtraExtraLarge)
        defer { window.isHidden = true }
        let text = try #require(page.view.descendants(of: UITextView.self).first)
        let room = text.bounds.width - text.textContainerInset.left - text.textContainerInset.right - 2 * text.textContainer.lineFragmentPadding
        let letters = try #require(text.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(WholeWords.longest(in: "Nutzungsbedingungen", font: letters) <= room)
        #expect(letters.pointSize > UIFont.preferredFont(forTextStyle: .body, compatibleWith: page.traitCollection).pointSize)
    }

    @Test(arguments: sizes)
    func aLineupsNameStandsInTheBarInLargeLetters(size: UIContentSizeCategory) throws {
        let page = LineupViewController(logins: [])
        let window = try Self.open(page, size: size)
        defer { window.isHidden = true }
        #expect(page.navigationItem.largeTitleDisplayMode == (size == .large ? .always : .never))
        #expect((page.navigationItem.titleView is FittingTitleView) == (size != .large))
    }

    @Test func aPageWithAnAddButtonShrinksItsTitle() throws {
        for page in [MutedKeywordsViewController(), StudioQuickMessagesViewController()] {
            let window = try Self.open(page, size: .large)
            defer { window.isHidden = true }
            let title = try #require(page.navigationItem.titleView as? FittingTitleView)
            #expect(title.text == page.title)
        }
    }

    @Test func aTitleThatOneLetterWouldBeLeftOfIsNotDrawn() throws {
        let title = FittingTitleView("Benachrichtigungen")
        let drawn = { try #require(title.descendants(of: UILabel.self).first).textColor }
        title.frame = CGRect(x: 0, y: 0, width: 160, height: 44)
        title.layoutIfNeeded()
        #expect(try drawn() == .label)
        title.frame.size.width = 40
        title.setNeedsLayout()
        title.layoutIfNeeded()
        #expect(try drawn() == .clear)
    }
}

/// Every picture was seen before and is `size` large.
private struct SeenPictures: ImageLoading {
    let size: CGSize

    func image(for url: URL, targetScale: CGFloat) async -> UIImage? { nil }
    func emoteImage(for emote: Emote, scale: EmoteScale) async -> UIImage? { nil }
    func badgeImage(for badge: Badge, scale: EmoteScale) async -> UIImage? { nil }
    func prefetch(_ urls: [URL]) {}
    func cachedImage(for url: URL) -> UIImage? {
        size.width > 0 ? UIGraphicsImageRenderer(size: size).image { _ in } : nil
    }
    func stillImage(for url: URL, targetScale: CGFloat) async -> UIImage? { nil }
    func earlierPreview(for url: URL) -> UIImage? { nil }
}
