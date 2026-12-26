import EmbrCore
import Testing
import UIKit

@testable import Embr

/// The Chats tab as one page in the style of the chat in front, and the capsules over it.
@MainActor
@Suite struct ChatsPageTests {
    private static func window() throws -> UIWindow {
        UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
    }

    private static func chip(_ effect: ChatCapsule.Effect = .none) -> ChatChip {
        let style = ChatStyle.templates.first(where: { $0.id == "inferno" })?.style ?? .plain
        let paint = style.capsulePaint(page: .black, text: .white, fallback: .white)
        return ChatChip(title: "LumenFox", isStyled: true, capsule: ChatCapsule(effect), paint: paint, isDark: true)
    }

    /// The ends were cut at a radius of their own, which made a lens of every capsule lower or higher than that.
    @Test(arguments: [CGFloat(28), 34, 36, 41.5, 64])
    func aCapsuleIsRoundAtItsEndsAtEveryHeight(height: CGFloat) throws {
        let cell = ChatChipCell(frame: CGRect(x: 0, y: 0, width: 140, height: height))
        cell.show(Self.chip(), animated: false)
        cell.layoutIfNeeded()
        let body = try #require(cell.contentView.subviews.first)
        #expect(body.layer.cornerRadius == height / 2)
        #expect(body.layer.cornerCurve == .circular)
        #expect(body.frame == cell.contentView.bounds)
    }

    @Test func aCapsuleIsDrawnOnlyOnce() throws {
        let cell = ChatChipCell(frame: CGRect(x: 0, y: 0, width: 140, height: 36))
        cell.show(Self.chip(.embers), animated: false)
        let body = try #require(cell.contentView.subviews.first)
        #expect(!body.isHidden)
        cell.setDrawnByStage(true)
        #expect(body.isHidden)
        cell.setDrawnByStage(false)
        #expect(!body.isHidden)
    }

    @Test func thePageTakesTheMessagesAwayAndIsAloneAfterwards() async throws {
        let window = try Self.window()
        let page = ChatsPageView(frame: window.bounds), leaving = UIView(frame: window.bounds), arriving = UIView(frame: window.bounds)
        window.addSubview(page)
        window.addSubview(arriving)
        window.isHidden = false
        defer { window.isHidden = true }
        let styles = ChatStyle.templates.map(\.style).filter { $0.page != nil }
        #expect(!page.show(nil, from: nil, animated: true))
        #expect(page.show(styles[0], from: .zero, over: leaving, animated: true))
        page.bring(arriving)
        #expect(arriving.layer.mask != nil)
        #expect(page.show(styles[1], from: CGPoint(x: 200, y: 100), animated: true))
        for _ in 0..<60 where page.subviews.count > 1 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(page.subviews.count == 1)
        #expect(page.subviews.first?.layer.mask == nil)
        #expect(arriving.layer.mask == nil)
        #expect(leaving.superview == nil)
        #expect(page.style == styles[1])
    }

    @Test func theBarsWearARoomsLookAndGiveItBack() throws {
        let bars = RootTabBarController()
        bars.loadViewIfNeeded()
        bars.wear(RoomLook(appearance: .dark, accent: .systemPink, onAccent: .white))
        #expect(bars.tabBar.overrideUserInterfaceStyle == .dark)
        #expect(bars.tabBar.tintColor == .systemPink)
        bars.wear(nil)
        #expect(bars.tabBar.overrideUserInterfaceStyle == .unspecified)
        #expect(bars.tabBar.tintColor != .systemPink)
    }
}
