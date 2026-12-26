import Combine
import EmbrCore
import MidgarBoardUI
import MidgarCommerce
import MidgarCore
import MidgarOffers
import MidgarOffersUI
import MidgarUI
import UIKit

/// The iPhone's sidebar over the first screen of each room, listing `EmbrSidebarOutline`: the channel to watch now,
/// every room, Founding Member on its stage while it is not yours, every section the iPad's sidebar lists, Embr Studio and the bug board. A swipe from the
/// leading edge or the bar button opens it; a window with the system's sidebar keeps that instead.
@MainActor
final class EmbrPhoneSidebar: NSObject {
    private typealias ID = EmbrSidebarOutline.Identifier

    private let sidebar: MidgarSidebar
    private weak var root: RootTabBarController?
    private var facts = EmbrSidebarOutline.Facts()
    private var listed: MidgarSidebarContent?
    private var isStale = true
    private var pending: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    /// How long the listing holds still before the sidebar reads it again: a live refresh moves the counts, the
    /// avatars and the badges a few times in a row.
    private static let settle = Duration.milliseconds(800)

    init(root: RootTabBarController) {
        self.root = root
        sidebar = MidgarSidebar(host: root, configuration: MidgarSidebarConfiguration(isStaged: { EmbrPhoneSidebar.isStaged }))
        super.init()
        sidebar.delegate = self
    }

    /// Starts listening for the swipe, and follows everything the outline reads.
    func install(changes: AnyPublisher<Void, Never>) {
        sidebar.install()
        changes
            .merge(with: SupporterStore.shared.changes, StudioProStore.shared.changes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated { self?.listingChanged() }
            }
            .store(in: &cancellables)
    }

    /// Builds the panel a moment after the window first shows, and gives the first look when it is due.
    func warm() {
        sidebar.warm()
        sidebar.peekWhenDue()
    }

    /// The app is going somewhere by its own hand, a link, a key command or a sheet, so an open panel goes at once.
    func leave() {
        sidebar.leave()
        DispatchQueue.main.async { [weak self] in self?.roomUncovered() }
    }

    /// The window changed shape or its rooms changed: each room's first screen gets the button or loses it, and a
    /// sidebar this window now has lists what it missed while the window had the system's.
    func roomsChanged(_ stacks: [UINavigationController]) {
        sidebar.widthChanged()
        for stack in stacks {
            stack.delegate = self
            if let first = stack.viewControllers.first { sidebar.offerButton(on: first) }
        }
        listingChanged()
    }

    /// A model moved. The sidebar reads the listing again once it has held still and no finger is on the screen in
    /// front, so no frame of a scroll, a swipe or a landing pays for it, and shows it when what it lists changed.
    private func listingChanged() {
        guard sidebar.isAvailable else { return }
        isStale = true
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            self?.readWhenStill()
        }
    }

    private func readWhenStill() {
        pending = nil
        guard isStale, sidebar.isAvailable, !isCovered else { return }
        if isUnderFinger { return listingChanged() }
        let shown = listed
        if read() != shown { sidebar.reload() }
    }

    /// What the sidebar lists now, kept for every later ask until the listing moves again.
    private func read() -> MidgarSidebarContent {
        facts = root?.sidebarFacts ?? EmbrSidebarOutline.Facts()
        facts.campaign = campaign
        let listing = EmbrSidebarOutline.content(facts)
        let content = facts.campaign == nil ? listing : listing.wearingOffer()
        listed = content
        isStale = false
        return content
    }

    /// The campaign that has the stage, unless a captured launch or the person it would speak to is better left alone.
    private var campaign: EmbrSidebarOutline.Campaign? {
        let offer = MidgarOffers.shared?.offer(at: .crown)
        guard MidgarOffers.isRehearsing || !Self.isStaged, StudioProStore.shared.welcomes(offer) else { return nil }
        if case .shelf = offer?.deal { return .studioPro }
        return .other
    }

    /// Whether the room in front shows a page over its first screen, where the sidebar cannot be opened. Redrawing the
    /// shut panel there held a stream's page for 75 ms about two seconds after it opened; what moved is read on the way
    /// back.
    private var isCovered: Bool { (root?.selectedNavigationController?.viewControllers.count ?? 0) > 1 }

    /// The room in front is back on its first screen, or another room is in front.
    func roomUncovered() {
        if isStale, !isCovered { listingChanged() }
    }

    /// Whether a finger holds or flings a list on the screen in front, whose frames a read must not share.
    private var isUnderFinger: Bool {
        guard let view = root?.selectedNavigationController?.topViewController?.viewIfLoaded else { return false }
        var queue: [UIView] = [view]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if let scroll = next as? UIScrollView, scroll.isTracking || scroll.isDecelerating { return true }
            queue.append(contentsOf: next.subviews.filter { !($0 is UICollectionViewCell) })
        }
        return false
    }

    /// A launch that drives itself, a screenshot route, a walk or the demo world, never spends the first look.
    nonisolated static var isStaged: Bool {
        #if DEBUG
        let process = ProcessInfo.processInfo
        return process.environment.keys.contains { $0.hasPrefix("SHOT_") || $0 == "EMBR_DEMO" } || process.arguments.contains("-embrDemo")
        #else
        return false
        #endif
    }

    private func go(to id: String) {
        guard let root, !MidgarBugBoard.open(sidebarItem: id) else { return }
        if id == ID.lead, let stream = facts.live.first?.stream {
            root.openChannel(id: stream.userID, login: stream.userLogin, name: stream.userName)
        } else if id == ID.studio {
            root.selectedNavigationController?.pushViewController(StudioSettingsViewController(), animated: true)
        } else if id == ID.member {
            root.present(SupporterViewController.sheet(placement: .sidebar), animated: true)
        } else if id == ID.studioPro {
            MidgarPaywallMoments.noteShown(placement: .sidebar)
            root.present(StudioProViewController.sheet(), animated: true)
        } else if let tab = RootTabBarController.Tab(rawValue: id) {
            root.select(tab)
        } else if let stream = facts.live.map(\.stream).first(where: { EmbrSidebarOutline.liveID($0) == id }) {
            root.openChannel(id: stream.userID, login: stream.userLogin, name: stream.userName)
        } else if let row = facts.groups.flatMap(\.rows).first(where: { $0.id == id }) {
            root.open(sidebarRow: row)
        } else {
            MidgarLog.error("Sidebar item \(id) has nowhere to go", category: .ui)
        }
    }
}

extension EmbrPhoneSidebar: MidgarSidebarDelegate {
    func sidebarContent(_ sidebar: MidgarSidebar) -> MidgarSidebarContent {
        listed ?? read()
    }

    func sidebarStandingItem(_ sidebar: MidgarSidebar) -> String? {
        root?.selectedRoom?.rawValue
    }

    /// The first screen of the room in front, at rest and with nothing presented over it.
    func sidebarFront(_ sidebar: MidgarSidebar) -> UIViewController? {
        guard let root, root.presentedViewController == nil, let stack = root.selectedNavigationController,
              stack.viewControllers.count == 1, stack.transitionCoordinator == nil else { return nil }
        return stack.topViewController
    }

    func sidebar(_ sidebar: MidgarSidebar, didSelect item: MidgarSidebarItem) { go(to: item.id) }

    func sidebar(_ sidebar: MidgarSidebar, didSelectLocked item: MidgarSidebarItem) { go(to: item.id) }

    func sidebarDidSelectHeader(_ sidebar: MidgarSidebar) { root?.presentSettings() }

    func sidebarDidSelectFooter(_ sidebar: MidgarSidebar) {
        root?.select(facts.user == nil ? .top : .following)
    }

    /// The Favorites hearth is a toy whose favorites are flung sideways, so a swipe on it is never the sidebar's.
    func sidebar(_ sidebar: MidgarSidebar, keepsSwipeAt view: UIView) -> Bool {
        view is HearthView
    }

    func sidebarYieldsToSystem(_ sidebar: MidgarSidebar) -> Bool {
        root?.showsTabletSidebar ?? true
    }

    func sidebar(_ sidebar: MidgarSidebar, imageFor art: MidgarSidebarArt) async -> UIImage? {
        if let flame = EmbrSidebarOutline.flame(in: art) { return flame.flameImage }
        if let id = EmbrSidebarOutline.userID(in: art, prefix: ID.avatarArt) { return root?.liveAvatar(id) }
        guard let id = EmbrSidebarOutline.userID(in: art, prefix: ID.thumbnailArt),
              let stream = facts.live.first(where: { $0.stream.userID == id })?.stream,
              let url = stream.thumbnailURL(width: 960, height: 540) else { return nil }
        return await ImageLoader.shared.image(for: url, targetScale: 3)
    }
}

extension EmbrPhoneSidebar: UINavigationControllerDelegate {
    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        sidebar.offerButton(on: viewController)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        root?.layOutColumn()
        guard navigationController.viewControllers.first === viewController else { return }
        roomUncovered()
        sidebar.peekWhenDue()
    }
}
