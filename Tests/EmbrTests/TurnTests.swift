import EmbrCore
import GRDB
import Testing
import UIKit

@testable import Embr

/// A window with a page in a frame of its own, which a test turns: an iPhone's window keeps the size of its screen whatever it
/// is told.
@MainActor
final class TurningWindow {
    private let window: UIWindow
    private let page: UIViewController
    private let sides: (width: NSLayoutConstraint, height: NSLayoutConstraint)

    init(_ page: UIViewController) throws {
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        self.page = page
        let root = UIViewController()
        sides = (page.view.widthAnchor.constraint(equalToConstant: 402), page.view.heightAnchor.constraint(equalToConstant: 874))
        window.rootViewController = root
        window.isHidden = false
        root.addChild(page)
        page.view.translatesAutoresizingMaskIntoConstraints = false
        root.view.addSubview(page.view)
        NSLayoutConstraint.activate([
            sides.width, sides.height, page.view.topAnchor.constraint(equalTo: root.view.topAnchor),
            page.view.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
        ])
        page.didMove(toParent: root)
    }

    /// Turns the page, with what the camera then takes from its sides, and gives it a moment to draw what it asked for. A real
    /// phone's page is `laidOutFirst` in its new size and hears only then which way it lies.
    func turn(to size: CGSize, beside camera: UIEdgeInsets = .zero, laidOutFirst: Bool = false, until ready: () -> Bool = { true }) async throws {
        page.additionalSafeAreaInsets = camera
        (sides.width.constant, sides.height.constant) = (size.width, size.height)
        if laidOutFirst { window.layoutIfNeeded() }
        window.traitOverrides.verticalSizeClass = size.width > size.height ? .compact : .regular
        for _ in 0 ..< 2 { window.layoutIfNeeded() }
        for _ in 0 ..< 100 where !ready() {
            try await Task.sleep(for: .milliseconds(20))
            window.layoutIfNeeded()
        }
        #expect(page.view.bounds.size == size)
    }

    func close() { window.isHidden = true }
}

/// What a turn must not leave behind on a page that was laid out the other way round.
@MainActor
@Suite struct TurnTests {
    /// A row made while the window lies on its side hears of no change, and wore the larger picture of an upright one beside
    /// rows with the small one.
    @Test(arguments: [(UIUserInterfaceSizeClass.compact, 128), (.regular, 148)])
    func aStreamsPictureFitsTheWindowItsRowIsMadeIn(height: UIUserInterfaceSizeClass, width: CGFloat) throws {
        let stream = LiveStream(
            id: "1", userID: "1", userLogin: "moss", userName: "Moss", gameID: "7", gameName: "Cozy Hollow", title: "Farm",
            viewerCount: 41_200, startedAt: .now, language: "en", thumbnailURLTemplate: "")
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 320, height: 84)
        let list = UICollectionViewController(collectionViewLayout: layout)
        var known: [UIUserInterfaceSizeClass] = []
        let registration = UICollectionView.CellRegistration<StreamCell, Int> { row, _, _ in
            known.append(row.traitCollection.verticalSizeClass)
            row.configure(with: stream)
        }
        let source = UICollectionViewDiffableDataSource<Int, Int>(collectionView: list.collectionView) { view, path, item in
            view.dequeueConfiguredReusableCell(using: registration, for: path, item: item)
        }
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        defer { window.isHidden = true }
        window.traitOverrides.verticalSizeClass = height
        window.rootViewController = list
        window.isHidden = false
        window.layoutIfNeeded()
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems([1, 2, 3])
        source.apply(snapshot, animatingDifferences: false)
        window.layoutIfNeeded()
        let rows = list.collectionView.visibleCells.compactMap { $0 as? StreamCell }
        #expect(rows.count == 3)
        #expect(rows.allSatisfy { $0.picture.bounds.width == width }, "\(rows.map(\.picture.bounds.width)), known as they were filled: \(known.map(\.rawValue))")
    }

    /// The message of an empty page wrapped in an upright phone's column and stayed that narrow on its side.
    @Test func aMessageTakesTheRoomItsPageGrowsBy() throws {
        let message = EmptyStateView(symbol: "books.vertical", message: "Star a clip to keep it here, and keep past broadcasts to watch later. A broadcast you leave part way through waits here too.")
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        defer { window.isHidden = true }
        let page = UIView(), root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        for view in [page, message] { view.translatesAutoresizingMaskIntoConstraints = false }
        root.view.addSubview(page)
        page.addSubview(message)
        let width = page.widthAnchor.constraint(equalToConstant: 320)
        NSLayoutConstraint.activate([
            width, page.topAnchor.constraint(equalTo: root.view.topAnchor), page.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            page.heightAnchor.constraint(equalToConstant: 400),
            message.centerXAnchor.constraint(equalTo: page.centerXAnchor), message.centerYAnchor.constraint(equalTo: page.centerYAnchor),
            message.leadingAnchor.constraint(greaterThanOrEqualTo: page.leadingAnchor, constant: 32),
        ])
        window.layoutIfNeeded()
        let words = try #require(message.descendants(of: UILabel.self).first { $0.text?.hasPrefix("Star") == true })
        let upright = words.bounds.size
        #expect(upright.width <= 256)
        width.constant = 700
        window.layoutIfNeeded()
        #expect(words.bounds.height < upright.height)
        width.constant = 320
        window.layoutIfNeeded()
        #expect(words.bounds.size == upright)
    }

    /// The system pins a keyboard of the app's own to the height it came up with and keeps the pin through a turn, so a phone on
    /// its side had the upright keyboard over the message field.
    @Test func theEmoteKeyboardIsAsTallAsThePhonesSideAllows() {
        let keyboard = EmoteKeyboardView(images: AppContainer.shared.images)
        keyboard.traitOverrides.horizontalSizeClass = .compact
        keyboard.updateTraitsIfNeeded()
        keyboard.fitHeight(landscape: false)
        let upright = keyboard.intrinsicContentSize.height
        let pin = keyboard.heightAnchor.constraint(equalToConstant: upright)
        pin.isActive = true
        keyboard.fitHeight(landscape: true)
        #expect(pin.constant == keyboard.intrinsicContentSize.height)
        #expect(pin.constant < upright)
    }

    /// The chips above the emotes stayed moved by the camera's strip once the phone stood upright again, the chosen one cut.
    @Test func theEmoteKeyboardsChipsStandWholeAfterATurn() async throws {
        func emote(_ name: String, _ provider: EmoteProvider) -> Emote {
            Emote(id: name, name: name, provider: provider, images: EmoteImageSet(urlsByScale: [:]))
        }
        let keyboard = EmoteKeyboardView(images: AppContainer.shared.images)
        keyboard.setCatalog(EmoteCatalog(
            global: ["e": emote("e", .twitch)],
            channel: ["a": emote("a", .twitch), "b": emote("b", .sevenTV), "c": emote("c", .betterTTV), "d": emote("d", .frankerFaceZ)]))
        let page = UIViewController()
        keyboard.translatesAutoresizingMaskIntoConstraints = false
        page.view.addSubview(keyboard)
        NSLayoutConstraint.activate([
            keyboard.leadingAnchor.constraint(equalTo: page.view.leadingAnchor), keyboard.trailingAnchor.constraint(equalTo: page.view.trailingAnchor),
            keyboard.bottomAnchor.constraint(equalTo: page.view.bottomAnchor),
        ])
        let window = try TurningWindow(page)
        defer { window.close() }
        let strip = try #require(keyboard.subviews.compactMap { $0 as? UIScrollView }.first { !($0 is UICollectionView) })
        let first = { strip.descendants(of: UIButton.self).first.map { $0.convert($0.bounds, to: keyboard).minX } ?? -1 }
        let upright = CGSize(width: 402, height: 874)
        try await window.turn(to: upright) { strip.contentSize.width > 402 }
        let edge = first()
        #expect(edge > 0)
        try await window.turn(to: CGSize(width: 874, height: 402), beside: UIEdgeInsets(top: 0, left: 62, bottom: 0, right: 62))
        #expect(first() == edge + 62)
        try await window.turn(to: upright)
        #expect(first() == edge)
    }

    /// A chat with a thread of three replies in it, every message long enough to wrap in an upright phone.
    private func chat() async throws -> ChatViewModel {
        let channel = ChannelInfo(id: "c", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "", title: "", language: "en")
        let model = ChatViewModel(room: AppContainer.shared.makeChatRoom(channel: channel, loggedIn: false, mode: .sample), currentUserLogin: "me")
        _ = await model.store.updateWidth(320)
        _ = await model.store.append((0 ..< 4).map { number in
            ChatMessage(
                id: "m\(number)", channelID: "c", timestamp: Date(timeIntervalSinceNow: Double(number) - 200),
                author: ChatUser(id: "7", login: "u7", displayName: "U7"),
                fragments: [.text("message \(number) is a sentence long enough to take one more line in a narrow chat than in a wide one")],
                reply: number == 0 ? nil : ReplyContext(
                    parentMessageID: "m0", parentUserID: "7", parentLogin: "u7", parentDisplayName: "U7", parentText: "message 0", threadParentMessageID: "m0"))
        })
        return model
    }

    /// The tiles with a chatter's numbers grew down the whole card once it had been turned, and left the messages no room.
    @Test func aChattersMessagesKeepTheirRoomThroughATurn() async throws {
        let api = TwitchAPIClient(transport: OneAnswer(response: HTTPResponse(status: 500, headers: [:], body: Data())), auth: AnyToken(), clientID: "test")
        let who = ChatUserCardViewController.Context(
            user: ChatUser(id: "7", login: "u7", displayName: "U7"), message: nil, channelLogin: nil, canChat: true, canModerate: false, isSelf: false)
        let card = ChatUserCardViewController(context: who, viewModel: try await chat(), api: api)
        let window = try TurningWindow(card)
        defer { window.close() }
        let upright = CGSize(width: 402, height: 640), numbers = { card.view.descendants(of: ChatterInsightView.self).first }
        try await window.turn(to: upright) { numbers()?.isHidden == false && (numbers()?.bounds.height ?? 0) > 20 }
        let tiles = try #require(numbers()), list = try #require(card.view.descendants(of: UICollectionView.self).first)
        let before = (tiles: tiles.bounds.height, list: list.bounds.height)
        #expect(before.tiles > 20 && before.list > 100)
        try await window.turn(to: CGSize(width: 874, height: 381)) { list.visibleCells.count == 4 }
        #expect(tiles.bounds.height <= before.tiles + 0.5)
        try await window.turn(to: upright) { list.visibleCells.count == 4 }
        #expect(abs(tiles.bounds.height - before.tiles) < 0.5 && abs(list.bounds.height - before.list) < 0.5, "\(before), then \(tiles.bounds.height), \(list.bounds.height)")
    }

    /// A message that only changed its width is the same row to the list, which kept the cells drawn for the other side.
    @Test func aThreadsMessagesAreDrawnForTheWidthTheyStandIn() async throws {
        let model = try await chat()
        let thread = ChatThreadViewController(viewModel: model, rootID: "m0", images: AppContainer.shared.images, canReply: false, currentUserLogin: nil)
        let window = try TurningWindow(thread)
        defer { window.close() }
        for size in [CGSize(width: 402, height: 640), CGSize(width: 874, height: 381), CGSize(width: 402, height: 640)] {
            let cells = { thread.view.descendants(of: MessageCell.self) }
            try await window.turn(to: size) { cells().count == 4 }
            try await Task.sleep(for: .milliseconds(200))
            thread.view.layoutIfNeeded()
            #expect(cells().count == 4)
            for cell in cells() {
                let words = try #require(cell.descendants(of: UILabel.self).first { $0.text?.contains("is a sentence") == true })
                let room = words.bounds.insetBy(dx: RoomyLabel.room, dy: RoomyLabel.room)
                let needed = words.sizeThatFits(CGSize(width: room.width, height: .greatestFiniteMagnitude)).height
                #expect(abs(room.height - needed) < 9, "\(room.height) for \(needed) in a window \(size.width) wide")
            }
        }
    }

    /// A reply that arrives must not move the ones being read: in a short thread they stay where they stand, and the new one
    /// comes in under them. A long thread goes on to it, unless the reader has gone back.
    @Test func aThreadsRepliesStayInPlaceAsOneArrives() async throws {
        let model = try await chat()
        let thread = ChatThreadViewController(viewModel: model, rootID: "m0", images: AppContainer.shared.images, canReply: false, currentUserLogin: nil)
        let window = try TurningWindow(thread)
        defer { window.close() }
        let cells = { thread.view.descendants(of: MessageCell.self) }
        let places = { Dictionary(cells().filter { !$0.isHidden }.compactMap { cell in cell.message.map { ($0.id, cell.convert(cell.bounds, to: thread.view).minY) } }, uniquingKeysWith: { first, _ in first }) }
        try await window.turn(to: CGSize(width: 402, height: 640)) { cells().count == 4 }
        let list = try #require(thread.view.descendants(of: UICollectionView.self).first { $0.numberOfItems(inSection: 0) == 3 })
        let before = places()
        try await arrive(4 ..< 5, in: model) { list.numberOfItems(inSection: 0) == 4 }
        let after = places()
        for (id, place) in before { #expect(abs((after[id] ?? .infinity) - place) < 0.5, "\(id) went from \(place) to \(String(describing: after[id]))") }
        #expect((after["m4"] ?? 0) > (after["m3"] ?? .infinity))
        try await arrive(5 ..< 20, in: model) { list.numberOfItems(inSection: 0) == 19 }
        try await Task.sleep(for: .milliseconds(700))
        #expect(abs(list.contentOffset.y + list.contentInset.top) < 1)
        list.contentOffset.y += 300
        list.layoutIfNeeded()
        let read = places()
        try await arrive(20 ..< 21, in: model) { list.numberOfItems(inSection: 0) == 20 }
        try await Task.sleep(for: .milliseconds(500))
        let still = places()
        let kept = read.keys.filter { still[$0] != nil }
        #expect(kept.count > 2)
        for id in kept { #expect(abs((still[id] ?? 0) - (read[id] ?? 0)) < 0.5, "\(id) went from \(read[id] ?? 0) to \(still[id] ?? 0) with the list at \(list.contentOffset.y) of \(list.contentSize.height)") }
    }

    private func arrive(_ numbers: Range<Int>, in model: ChatViewModel, until shown: () -> Bool) async throws {
        let messages = numbers.map { number in
            ChatMessage(
                id: "m\(number)", channelID: "c", timestamp: Date(timeIntervalSinceNow: Double(number) - 200),
                author: ChatUser(id: "8", login: "u8", displayName: "U8"), fragments: [.text("@U7 reply \(number)")],
                reply: ReplyContext(parentMessageID: "m0", parentUserID: "7", parentLogin: "u7", parentDisplayName: "U7", parentText: "message 0", threadParentMessageID: "m0"))
        }
        _ = await model.store.append(messages)
        model.arrivalsSubject.send(messages)
        for _ in 0 ..< 100 where !shown() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(shown())
    }

    /// The picture over a category or a streamer filled a phone held sideways, and the name stood under the screen's edge. The
    /// poster stood under the camera, away from the sections' column, and after a turn the row kept its upright height, with
    /// nothing under the name.
    @Test func aCategorysHeadAndSectionsFitAPhonesSide() async throws {
        let page = DetailPageView(), head = DetailHeroView(poster: .cover, aspect: 1.6), section = UIView(), root = UIViewController()
        head.titleLabel.text = "Cozy Hollow"
        head.chips.setChips(["Cozy", "Farming"])
        page.setHero(head)
        page.setBlocks([DetailBlock("live", "1") {
            section.heightAnchor.constraint(equalToConstant: 44).isActive = true
            return section
        }])
        root.view = page
        let window = try TurningWindow(root)
        defer { window.close() }
        var pictures: [CGFloat] = []
        for size in [CGSize(width: 402, height: 874), CGSize(width: 874, height: 402), CGSize(width: 402, height: 874)] {
            try await window.turn(to: size, beside: size.width > size.height ? UIEdgeInsets(top: 0, left: 62, bottom: 0, right: 62) : .zero)
            let gap = section.convert(section.bounds, to: page).minY - head.convert(head.bounds, to: page).maxY
            #expect(abs(gap - 20) < 1, "\(gap) pt between the head and the first section in \(size)")
            #expect(abs(head.poster.convert(head.poster.bounds, to: page).minX - section.convert(section.bounds, to: page).minX) < 1)
            pictures.append(head.backdrop.bounds.height - page.safeAreaInsets.top / 2)
        }
        #expect(pictures[1] < pictures[0] && pictures[2] == pictures[0], "\(pictures)")
    }

    /// Library pushed over a room on a phone held sideways took the camera's side for its margin as well, so a row of clips
    /// ended far from the edge.
    @Test(arguments: [(62, 62), (0, 84)]) func aPushedLibraryKeepsThePagesMargins(left: CGFloat, right: CGFloat) async throws {
        final class Arrival: NSObject, UINavigationControllerDelegate {
            private(set) var hasArrived = false

            func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
                hasArrived = viewController is LibraryViewController
            }
        }
        let library = LibraryViewController(), stack = UINavigationController(rootViewController: UIViewController()), arrival = Arrival()
        let window = try TurningWindow(stack)
        defer { window.close() }
        let side = CGSize(width: 874, height: 402), covered = UIEdgeInsets(top: 0, left: left, bottom: 0, right: right)
        try await window.turn(to: side, beside: covered)
        stack.delegate = arrival
        stack.pushViewController(library, animated: true)
        try await window.turn(to: side, beside: covered) { arrival.hasArrived }
        try await Task.sleep(for: .milliseconds(200))
        #expect(arrival.hasArrived)
        for (size, beside) in [(side, covered), (CGSize(width: 402, height: 874), .zero), (side, covered)] {
            try await window.turn(to: size, beside: beside)
            let page: UIView = library.view, list: UICollectionView = library.collectionView, own = page.layoutMargins.left - page.safeAreaInsets.left
            let margins = (left: list.layoutMargins.left - list.safeAreaInsets.left, right: list.layoutMargins.right - list.safeAreaInsets.right)
            #expect(own > 0 && page.safeAreaInsets.right == beside.right)
            #expect(margins.left == own && margins.right == own, "\(margins) for \(own) in \(size)")
        }
    }

    /// The frosted strip under the navigation bar is as wide as the list, and beside the camera it ended in two hard edges.
    @Test(arguments: [(62, 62, 0, 874), (84, 0, 84, 874), (0, 84, 0, 790), (0, 0, 0, 874)])
    func aListReachesTheEdgesWhereBothSidesAreCovered(left: CGFloat, right: CGFloat, start: CGFloat, end: CGFloat) async throws {
        let page = UIViewController(), list = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        list.translatesAutoresizingMaskIntoConstraints = false
        page.view.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: page.view.topAnchor), list.bottomAnchor.constraint(equalTo: page.view.bottomAnchor),
        ] + list.constraintsToSides(of: page.view))
        let window = try TurningWindow(page)
        defer { window.close() }
        try await window.turn(to: CGSize(width: 874, height: 402), beside: UIEdgeInsets(top: 0, left: left, bottom: 0, right: right))
        #expect(list.frame.minX == start && list.frame.maxX == end, "\(list.frame)")
    }

    /// Rows of a list that reaches under the camera stand where they stand in one that keeps beside it.
    @Test func rowsKeepClearOfTheCameraInAListThatReachesTheEdges() async throws {
        let sections: [(name: String, make: @MainActor (any NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection)] = [
            ("streams", { StreamListLayout.streamsSection(environment: $0) }),
            ("channels", { StreamListLayout.channelRowsSection(environment: $0, estimatedHeight: 56) }),
            ("spotlight", { StreamListLayout.spotlightRail(environment: $0) }),
            ("categories", { StreamListLayout.categoriesSection(environment: $0) }),
            ("rail of categories", { StreamListLayout.categoryRail(environment: $0, withDetail: true) }),
            ("rail of streams", { StreamListLayout.streamRail(environment: $0, fraction: 0.62, range: 220 ... 300) }),
            ("found channels", { SearchLayout.section(.channels, scope: .all, environment: $0, fold: nil) }),
            ("recent searches", { SearchLayout.section(.recent, scope: .all, environment: $0, fold: nil) }),
            ("sort", { SearchLayout.section(.refine, scope: .all, environment: $0, fold: nil) }),
            ("saved clips", { LibraryViewController.grid(environment: $0) }),
            ("rail of the library", { LibraryViewController.rail(environment: $0) }),
        ]
        let page = UIViewController(), window = try TurningWindow(page)
        defer { window.close() }
        try await window.turn(to: CGSize(width: 874, height: 402), beside: UIEdgeInsets(top: 0, left: 62, bottom: 0, right: 62))
        for section in sections {
            var stands: [[CGRect]] = []
            for reaches in [false, true] {
                let layout = UICollectionViewCompositionalLayout { _, environment in MainActor.assumeIsolated { section.make(environment) } }
                let list = UICollectionView(frame: .zero, collectionViewLayout: layout)
                let row = UICollectionView.CellRegistration<UICollectionViewListCell, Int> { cell, _, _ in cell.accessories = [.disclosureIndicator()] }
                let heading = UICollectionView.SupplementaryRegistration<UICollectionReusableView>(elementKind: UICollectionView.elementKindSectionHeader) { _, _, _ in }
                let source = UICollectionViewDiffableDataSource<Int, Int>(collectionView: list) { $0.dequeueConfiguredReusableCell(using: row, for: $1, item: $2) }
                source.supplementaryViewProvider = { list, _, path in list.dequeueConfiguredReusableSupplementary(using: heading, for: path) }
                list.translatesAutoresizingMaskIntoConstraints = false
                page.view.addSubview(list)
                NSLayoutConstraint.activate([
                    list.topAnchor.constraint(equalTo: page.view.topAnchor), list.bottomAnchor.constraint(equalTo: page.view.bottomAnchor),
                ] + (reaches ? list.constraintsToSides(of: page.view) : [
                    list.leadingAnchor.constraint(equalTo: page.view.safeAreaLayoutGuide.leadingAnchor),
                    list.trailingAnchor.constraint(equalTo: page.view.safeAreaLayoutGuide.trailingAnchor),
                ]))
                page.view.layoutIfNeeded()
                list.takePageMargins()
                var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
                snapshot.appendSections([0])
                snapshot.appendItems(Array(0 ..< 8))
                await source.apply(snapshot, animatingDifferences: false)
                page.view.layoutIfNeeded()
                let cell = list.cellForItem(at: [0, 0]), header = list.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: [0, 0])
                let parts: [UIView?] = [cell, cell?.contentView, header]
                stands.append(parts.compactMap { $0.map { $0.convert($0.bounds, to: page.view) } })
                #expect(list.bounds.width == (reaches ? 874 : 750))
                list.removeFromSuperview()
            }
            #expect(!stands[0].isEmpty && stands[0].allSatisfy { $0.minX >= 62 && $0.minX < 100 }, "\(section.name): \(stands[0])")
            #expect(stands[0].map { [$0.minX, $0.width] } == stands[1].map { [$0.minX, $0.width] }, "\(section.name): \(stands[0]) beside the camera, \(stands[1]) under it")
        }
    }

    /// A phone held sideways had no room for the first page, so what Embr is and what is agreed to were squeezed away, and
    /// larger letters would have been squeezed upright too.
    @Test(arguments: [CGSize(width: 874, height: 402), CGSize(width: 402, height: 874), CGSize(width: 375, height: 667)], [UIContentSizeCategory.large, .extraExtraExtraLarge])
    func theFirstPageShowsAllItsWords(size: CGSize, letters: UIContentSizeCategory) async throws {
        let page = OnboardingViewController {}, isSideways = size.width > size.height
        let window = try TurningWindow(page)
        defer { window.close() }
        page.traitOverrides.preferredContentSizeCategory = letters
        try await window.turn(to: size, beside: isSideways ? UIEdgeInsets(top: 0, left: 62, bottom: 0, right: 62) : .zero)
        let scroll = try #require(page.view.descendants(of: UIScrollView.self).first)
        let words = page.view.descendants(of: UILabel.self).filter { $0.text?.isEmpty == false }
        #expect(words.count == 10)
        for label in words {
            let place = label.convert(label.bounds, to: scroll), whole = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
            #expect(label.bounds.height >= whole - 1, "\(label.text ?? ""): \(label.bounds.size), needs \(whole)")
            #expect(CGRect(origin: .zero, size: scroll.contentSize).insetBy(dx: -0.5, dy: -0.5).contains(place), "\(label.text ?? ""): \(place) in \(scroll.contentSize)")
        }
        #expect(letters != .large || scroll.contentSize.height <= scroll.bounds.height, "\(scroll.contentSize) in \(scroll.bounds.size)")
    }

    /// While a phone stands up again its page is laid out once in the upright width with the two columns of a sideways one,
    /// and the words wrapped in 149 points then held the whole page that narrow.
    @Test(arguments: [UIContentSizeCategory.large, .extraExtraExtraLarge])
    func theFirstPageIsAsWideAsBeforeOnceThePhoneStandsAgain(letters: UIContentSizeCategory) async throws {
        let page = OnboardingViewController {}, window = try TurningWindow(page), upright = CGSize(width: 402, height: 874)
        defer { window.close() }
        page.traitOverrides.preferredContentSizeCategory = letters
        try await window.turn(to: upright)
        let words = page.view.descendants(of: UILabel.self).filter { $0.text?.isEmpty == false }
        let before = words.map { $0.convert($0.bounds, to: page.view) }
        try await window.turn(to: CGSize(width: 874, height: 402), beside: UIEdgeInsets(top: 0, left: 62, bottom: 0, right: 62), laidOutFirst: true)
        try await window.turn(to: upright, laidOutFirst: true)
        for (label, place) in zip(words, before) {
            let now = label.convert(label.bounds, to: page.view)
            #expect(abs(now.minX - place.minX) < 1 && abs(now.width - place.width) < 1, "\(label.text ?? ""): \(place) before, \(now) after")
        }
    }

    /// The view inside a row that reaches under the camera stands beside it already, and the row's margins hold the camera's side
    /// as well: counted twice, videos, chatters and Studio's activity began and ended far from the edges.
    @Test(arguments: [(62, 62), (0, 84), (0, 0)], [UIContentInsetsReference.automatic, .none, .safeArea])
    func aRowsContentCountsTheCameraOnce(covered: (left: CGFloat, right: CGFloat), reference: UIContentInsetsReference) async throws {
        let layout = UICollectionViewCompositionalLayout { _, environment in
            MainActor.assumeIsolated {
                let list = NSCollectionLayoutSection.list(using: UICollectionLayoutListConfiguration(appearance: .plain), layoutEnvironment: environment)
                list.contentInsetsReference = reference
                return list
            }
        }
        let page = UICollectionViewController(collectionViewLayout: layout), window = try TurningWindow(page)
        defer { window.close() }
        try await window.turn(to: CGSize(width: 874, height: 402), beside: UIEdgeInsets(top: 0, left: covered.left, bottom: 0, right: covered.right))
        let list: UICollectionView = page.collectionView
        let registration = UICollectionView.CellRegistration<MarginedListCell, Int> { row, _, _ in
            row.contentView.heightAnchor.constraint(equalToConstant: 60).isActive = true
        }
        let source = UICollectionViewDiffableDataSource<Int, Int>(collectionView: list) { $0.dequeueConfiguredReusableCell(using: registration, for: $1, item: $2) }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems([1, 2])
        await source.apply(snapshot, animatingDifferences: false)
        list.layoutIfNeeded()
        let row = try #require(list.cellForItem(at: [0, 0]) as? MarginedListCell)
        let sides = row.contentView.convert(row.sides.layoutFrame, to: page.view), margin = sides.minX - covered.left
        #expect(margin > 0 && margin < 30 && sides.maxX == 874 - covered.right - margin, "\(sides)")
    }

    /// UIKit takes what covers the list's side off the end of the line under a row once more, though the row stands beside it
    /// already, and the line stopped well short of the arrow over it.
    @Test(arguments: [(62, 62), (0, 84), (0, 0)], [true, false])
    func aRowsDividerEndsWithItsContent(covered: (left: CGFloat, right: CGFloat), isResult: Bool) async throws {
        let layout = UICollectionViewCompositionalLayout { _, environment in
            MainActor.assumeIsolated {
                let list = NSCollectionLayoutSection.list(using: UICollectionLayoutListConfiguration(appearance: .plain), layoutEnvironment: environment)
                list.contentInsetsReference = isResult ? .safeArea : .automatic
                return list
            }
        }
        let page = UICollectionViewController(collectionViewLayout: layout), window = try TurningWindow(page)
        defer { window.close() }
        try await window.turn(to: CGSize(width: 874, height: 402), beside: UIEdgeInsets(top: 0, left: covered.left, bottom: 0, right: covered.right))
        let list: UICollectionView = page.collectionView
        let channel = ChannelInfo(id: "1", broadcasterLogin: "moss", broadcasterName: "Moss", gameID: "1", gameName: "Art At Dusk", title: "Painting a harbour", language: "en", isLive: false)
        let result = UICollectionView.CellRegistration<SearchChannelCell, Int> { row, _, _ in
            row.configure(with: RankedChannel(channel: channel, stream: nil, match: .exact), query: "moss", alignsWithMargins: false)
        }
        let person = UICollectionView.CellRegistration<ChatterCell, Int> { row, _, _ in
            row.configure(ChatterCell.Model(name: "Moss", nameColor: .label, picture: UIImage(), badges: [], when: "1 min ago", line: "hi", lineIsQuote: true, stats: NSAttributedString()), images: AppContainer.shared.images)
        }
        let source = UICollectionViewDiffableDataSource<Int, Int>(collectionView: list) { view, path, item in
            isResult ? view.dequeueConfiguredReusableCell(using: result, for: path, item: item) : view.dequeueConfiguredReusableCell(using: person, for: path, item: item)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems([1, 2])
        await source.apply(snapshot, animatingDifferences: false)
        list.layoutIfNeeded()
        let row = try #require(list.cellForItem(at: [0, 0]) as? UICollectionViewListCell)
        let line = row.convert(row.separatorLayoutGuide.layoutFrame, to: page.view), content = row.convert(row.layoutMarginsGuide.layoutFrame, to: page.view)
        #expect(line.maxX == content.maxX && line.maxX < 874 - covered.right && line.maxX > 874 - covered.right - 30, "\(line) under \(content)")
        #expect(line.minX > content.minX + 30)
    }

    /// A label goes on wrapping at the width it first had.
    @Test func aWhispersBubbleTakesTheRoomItsPageGrowsBy() async throws {
        let partner = ActivityChannel(id: "9", login: "crane", name: "Crane")
        let center = WhisperCenter(database: DatabaseManager(queue: try DatabaseQueue()), defaults: try #require(UserDefaults(suiteName: "TurnTests")))
        center.poseForScreenshot([Whisper(id: "1", partner: partner, text: "are you coming to the watch party this saturday?", at: .now, isOutgoing: false)], granted: true, readThrough: [:])
        let page = WhisperThreadViewController(partner: partner, center: center)
        let window = try TurningWindow(page)
        defer { window.close() }
        let words = { page.view.descendants(of: UILabel.self).first { $0.text?.hasPrefix("are you coming") == true } }
        var heights: [CGFloat] = []
        for size in [CGSize(width: 402, height: 874), CGSize(width: 874, height: 402), CGSize(width: 402, height: 874)] {
            try await window.turn(to: size)
            heights.append(try #require(words()).bounds.height)
        }
        #expect(heights[1] < heights[0] && heights[2] == heights[0], "\(heights)")
    }

    /// A column held to its page's sides leaves what the page scrolls zero points wide, and UIKit then passes over every call to
    /// bring a part of it into view.
    @Test(arguments: ["Founding Member", "Studio Pro", "Subtitle Look", "Chat Message"])
    func aPageBringsItsFootIntoView(name: String) async throws {
        let clip = Clip(id: "a", broadcasterID: "1", broadcasterName: "Moss", creatorName: "Crane", title: "Farm", viewCount: 1, createdAt: .now, thumbnailURL: nil, url: nil)
        let page: UIViewController = switch name {
        case "Founding Member": SupporterViewController(placement: .settings)
        case "Studio Pro": StudioProViewController()
        case "Subtitle Look": SubtitleLookViewController(subtitles: nil)
        default: ShareComposerViewController(page: .clip(clip))
        }
        let window = try TurningWindow(page)
        defer { window.close() }
        let scroll = try #require(page.view.subviews.compactMap { $0 as? UIScrollView }.first)
        try await window.turn(to: CGSize(width: 375, height: 300)) { scroll.contentSize.height > 400 }
        let foot = CGRect(x: 40, y: scroll.contentSize.height - 20, width: 20, height: 20)
        #expect(!scroll.bounds.intersects(foot))
        scroll.scrollRectToVisible(foot, animated: false)
        #expect(scroll.bounds.contains(foot) && scroll.contentSize.width == scroll.bounds.width, "\(foot) in \(scroll.bounds) of \(scroll.contentSize)")
    }

    /// A phone hangs an integrated search field from the toolbar, which Settings does not have: the field lay across the page's
    /// first row from one edge of the screen to the other. iOS 26 throws at a `searchBarPlacementBarButtonItem` in a
    /// navigation bar where 27 takes it, so this has to run on both.
    @Test func settingsSearchFieldStandsInTheBarOnAPhonesSide() async throws {
        let page = SettingsPageViewController(title: "Settings", changes: nil) { _ in [] }
        page.searchEntries = { [] }
        page.offerDone(UIAction { _ in })
        let stack = UINavigationController(rootViewController: page)
        let window = try TurningWindow(stack)
        defer { window.close() }
        let place = { stack.view.descendants(of: UISearchTextField.self).first.map { $0.convert($0.bounds, to: stack.navigationBar) } ?? .null }
        let stands = {
            let field = place(), bar = stack.navigationBar.bounds
            return bar.contains(CGPoint(x: field.midX, y: field.midY)) && field.width < bar.width / 2
        }
        try await window.turn(to: CGSize(width: 874, height: 402), until: stands)
        #expect(stands(), "\(place()) in \(stack.navigationBar.bounds)")
    }
}
