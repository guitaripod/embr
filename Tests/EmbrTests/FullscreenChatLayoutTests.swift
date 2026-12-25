import Testing
import UIKit
import EmbrCore

@testable import Embr

@MainActor
@Suite struct FullscreenChatLayoutTests {
    @Test func aWideWindowPutsChatUnderThePictureAndATallOneBesideIt() {
        #expect(FullscreenChatLayout.automatic(for: CGSize(width: 951, height: 669)) == .band)
        #expect(FullscreenChatLayout.automatic(for: CGSize(width: 669, height: 951)) == .page)
    }

    @Test func aPhoneShapedWindowKeepsTheOverlayItAlwaysHad() {
        #expect(FullscreenChatLayout.automatic(for: CGSize(width: 466, height: 678)) == .glass)
        #expect(FullscreenChatLayout.automatic(for: CGSize(width: 678, height: 466)) == .glass)
    }

    @Test func aPhoneOnItsSideKeepsTheFocusedPictureToLessThanHalfItsHeight() {
        let area = CGRect(x: 62, y: 0, width: 750, height: 399)
        let width = FullscreenChatStageView.focusCardWidth(in: CGSize(width: 874, height: 420), area: area)
        #expect(width * 9 / 16 <= area.height * 0.4 + 0.5)
        #expect(width >= 260)
    }

    @Test func anIPadKeepsItsFullSizedFocusedPicture() {
        let area = CGRect(x: 0, y: 24, width: 1194, height: 790)
        #expect(FullscreenChatStageView.focusCardWidth(in: CGSize(width: 1194, height: 834), area: area) == 430)
    }

    /// A stack view counts a hide repeated inside an animation; showing the chat column again after a full-screen
    /// stage was rebuilt twice must still give it its height back.
    @Test func aColumnHiddenTwiceInsideAnimationsComesBackWhenShown() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let info = UIView()
        let chat = UIView()
        let stack = UIStackView(arrangedSubviews: [info, chat])
        stack.axis = .vertical
        stack.frame = window.bounds
        info.heightAnchor.constraint(equalToConstant: 120).isActive = true
        window.addSubview(stack)
        window.isHidden = false
        for _ in 0..<3 {
            UIView.animate(withDuration: 0.3) {
                ChannelViewController.setArranged(chat, hidden: true)
                stack.layoutIfNeeded()
            }
        }
        UIView.animate(withDuration: 0.3) {
            ChannelViewController.setArranged(chat, hidden: false)
            stack.layoutIfNeeded()
        }
        stack.layoutIfNeeded()
        #expect(!chat.isHidden)
        #expect(chat.frame.height == 680)
        window.isHidden = true
    }

    @Test func theControlStepsThroughEveryLayoutAndComesBack() {
        var seen: [FullscreenChatLayout] = []
        var layout = FullscreenChatLayout.page
        for _ in FullscreenChatLayout.allCases {
            seen.append(layout)
            layout = layout.next
        }
        #expect(seen == FullscreenChatLayout.allCases)
        #expect(layout == .page)
    }

    @Test func onlyTheDividedLayoutsKeepClearOfTheBars() {
        #expect(FullscreenChatLayout.page.dividesTheWindow)
        #expect(FullscreenChatLayout.band.dividesTheWindow)
        #expect(!FullscreenChatLayout.glass.dividesTheWindow)
        #expect(!FullscreenChatLayout.focus.dividesTheWindow)
        #expect(!FullscreenChatLayout.ticker.dividesTheWindow)
    }

    @Test func theChatColumnTakesAThirdOfTheWindowWithinBoundsThePictureCanLiveWith() {
        #expect(abs(FullscreenChatLayout.columnWidth(0, windowWidth: 852) - 306.72) < 0.01)
        #expect(FullscreenChatLayout.columnWidth(0, windowWidth: 700) == 294)
        #expect(FullscreenChatLayout.columnWidth(900, windowWidth: 1000) == 620)
        #expect(abs(FullscreenChatLayout.columnWidth(0, windowWidth: 460) - 193.2) < 0.01)
    }

    @Test func aTabletsPictureTakesTheRoomBeyondAPhonesColumn() {
        #expect(FullscreenChatLayout.columnWidth(0, windowWidth: 1000) == 344)
        #expect(FullscreenChatLayout.columnWidth(0, windowWidth: 1210) == 344)
        #expect(abs(FullscreenChatLayout.columnWidth(0, windowWidth: 1376) - 385.28) < 0.01)
        #expect(FullscreenChatLayout.columnWidth(420, windowWidth: 1210) == 420)
    }

    @Test func theBandTakesAThirdOfTheHeightWithinBounds() {
        #expect(FullscreenChatLayout.bandHeight(for: 669) == 227.46)
        #expect(FullscreenChatLayout.bandHeight(for: 300) == 190)
        #expect(FullscreenChatLayout.bandHeight(for: 2000) == 430)
    }

    @Test func everyLayoutHasWordsForAMenu() {
        for layout in FullscreenChatLayout.allCases {
            #expect(!layout.title.isEmpty)
            #expect(UIImage(systemName: layout.symbol) != nil)
        }
    }
}

@MainActor
@Suite struct FullscreenChatStageViewTests {
    /// Hidden, but never without a size, which would end the app as a list that took in messages meanwhile comes back.
    private func isOutOfSight(_ pane: UIView) -> Bool {
        pane.isHidden && !pane.bounds.isEmpty
    }

    private func stage(_ layout: FullscreenChatLayout, size: CGSize, band: CGFloat = 227, width: CGFloat = 340) -> FullscreenChatStageView {
        let stage = FullscreenChatStageView()
        stage.layout = layout
        stage.band = band
        stage.chatWidth = width
        stage.frame = CGRect(origin: .zero, size: size)
        stage.layoutIfNeeded()
        return stage
    }

    @Test func besideCHatTakesTheTrailingPageAndThePictureTheRest() {
        let view = stage(.page, size: CGSize(width: 951, height: 669))
        #expect(view.chatPane.frame == CGRect(x: 611, y: 0, width: 340, height: 669))
        #expect(view.videoPane.frame == CGRect(x: 0, y: 0, width: 611, height: 669))
    }

    @Test func besideATallWindowPutsThePictureOnTopAtItsOwnShape() {
        let view = stage(.page, size: CGSize(width: 669, height: 951))
        #expect(view.videoPane.frame == CGRect(x: 0, y: 0, width: 669, height: 376))
        #expect(view.chatPane.frame.minY == view.videoPane.frame.maxY)
        #expect(view.chatPane.frame.width == 669)
        #expect(view.chatPane.frame.maxY == 951)
    }

    @Test(arguments: [CGSize(width: 874, height: 402), CGSize(width: 440, height: 956)])
    func besideTheChatRunsToTheScreensEdgesAndThePictureStandsOnBlack(size: CGSize) throws {
        let page = UIViewController(), window = UIWindow(frame: CGRect(origin: .zero, size: size))
        let isUpright = size.height > size.width
        page.additionalSafeAreaInsets = isUpright ? UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0) : UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
        window.rootViewController = page
        window.isHidden = false
        defer { window.isHidden = true }
        let view = FullscreenChatStageView()
        view.layout = .page
        view.chatWidth = 300.4
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = page.view.bounds
        page.view.addSubview(view)
        window.layoutIfNeeded()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        try #require(view.safeAreaInsets.bottom >= 21)
        #expect(view.chatPane.frame.maxY == size.height)
        #expect(view.chatPane.frame.maxX == size.width)
        #expect(view.videoPane.frame.minX == view.safeAreaInsets.left)
        #expect(isUpright || view.videoPane.frame.maxX == view.chatPane.frame.minX)
        let ground = try #require(view.subviews.first { $0 !== view.videoPane && $0.backgroundColor == .black })
        let top = view.safeAreaInsets.top
        #expect(ground.frame == (isUpright ? .zero : CGRect(x: 0, y: top, width: view.chatPane.frame.minX, height: size.height - top)))
        view.hidesChat = true
        view.layoutIfNeeded()
        #expect(ground.frame == .zero)
    }

    @Test func aDuoFoldedLikeALaptopHasThePictureAboveTheCreaseAndTheChatUnderIt() {
        let view = stage(.page, size: CGSize(width: 669, height: 951))
        view.fold = .horizontal(minY: 455, maxY: 495)
        view.layoutIfNeeded()
        #expect(view.videoPane.frame == CGRect(x: 0, y: 0, width: 669, height: 455))
        #expect(view.chatPane.frame == CGRect(x: 0, y: 495, width: 669, height: 456))
    }

    @Test(arguments: [
        (FullscreenChatLayout.glass, CGRect(x: 12, y: 495, width: 645, height: 444)),
        (.band, CGRect(x: 0, y: 495, width: 669, height: 456)),
        (.ticker, .zero),
    ])
    func aDuoFoldedLikeALaptopNeverBendsThePicture(layout: FullscreenChatLayout, chat: CGRect) throws {
        let view = stage(layout, size: CGSize(width: 669, height: 951))
        var cover: PictureCover?
        view.onPictureCovered = { cover = $0 }
        view.fold = .horizontal(minY: 455, maxY: 495)
        view.layoutIfNeeded()
        let upright = CGRect(x: 0, y: 0, width: 669, height: 455)
        let ground = try #require(view.subviews.first { $0 !== view.videoPane && $0.backgroundColor == .black })
        #expect(view.videoPane.frame == upright)
        #expect(chat.isEmpty ? isOutOfSight(view.chatPane) : view.chatPane.frame == chat)
        #expect(ground.frame == view.bounds)
        #expect(view.overlayResizeHandle.isHidden)
        #expect(cover == PictureCover())
        view.hidesChat = true
        view.layoutIfNeeded()
        #expect(view.videoPane.frame == upright)
        #expect(isOutOfSight(view.chatPane))
        #expect(ground.frame == view.bounds)
        view.fold = nil
        view.layoutIfNeeded()
        #expect(view.videoPane.frame == view.bounds)
        #expect(ground.frame == .zero)
    }

    @Test func aCardOnTheLowerHalfHasNoWidthOrSideToChoose() {
        let view = stage(.glass, size: CGSize(width: 669, height: 951))
        #expect(view.cardPan.isEnabled && view.cardPinch.isEnabled)
        view.fold = .horizontal(minY: 455, maxY: 495)
        view.layoutIfNeeded()
        #expect(!view.cardPan.isEnabled && !view.cardPinch.isEnabled)
        #expect(view.cardTwoFingerTap.isEnabled)
        view.fold = .horizontal(minY: 780, maxY: 820)
        view.layoutIfNeeded()
        #expect(view.cardPan.isEnabled)
        #expect(view.videoPane.frame == view.bounds)
    }

    @Test func aPicturePassesBetweenTheCornersOfAClosedDuoHeldSideways() {
        let window = CGRect(x: 0, y: 0, width: 678, height: 466), area = CGRect(x: 84, y: 0, width: 594, height: 445)
        #expect(FullscreenChatStageView.clearsCamera(in: window, area: area, seam: 393))
        #expect(!FullscreenChatStageView.clearsCamera(in: window, area: area, seam: 560))
    }

    @Test func theBandSitsUnderThePictureAtTheHeightItWasGiven() {
        let view = stage(.band, size: CGSize(width: 951, height: 669), band: 240)
        #expect(view.chatPane.frame == CGRect(x: 0, y: 429, width: 951, height: 240))
        #expect(view.videoPane.frame == CGRect(x: 0, y: 0, width: 951, height: 429))
    }

    @Test func overlayFloatsACardInsideTheSafeArea() {
        let view = stage(.glass, size: CGSize(width: 951, height: 669))
        #expect(view.videoPane.frame == CGRect(x: 0, y: 0, width: 951, height: 669))
        #expect(view.chatPane.frame == CGRect(x: 599, y: 12, width: 340, height: 645))
    }

    @Test func chatFirstFloatsThePictureInTheTopRightBesideTheChipWhereChatLinesAreShort() {
        let view = stage(.focus, size: CGSize(width: 951, height: 669))
        #expect(view.chatPane.frame == CGRect(x: 0, y: 0, width: 951, height: 669))
        #expect(view.videoPane.frame == CGRect(x: 488, y: 12, width: 399, height: 224))
    }

    @Test func theTickerLeavesTheWholeWindowToThePicture() {
        let view = stage(.ticker, size: CGSize(width: 951, height: 669))
        #expect(view.videoPane.frame == CGRect(x: 0, y: 0, width: 951, height: 669))
        #expect(isOutOfSight(view.chatPane))
    }

    @Test func aDraggedOverlayWidthOverridesThePresetInsideTheSafeArea() {
        let view = stage(.glass, size: CGSize(width: 951, height: 669))
        view.overlayWidth = 280
        view.layoutIfNeeded()
        #expect(view.chatPane.frame == CGRect(x: 659, y: 12, width: 280, height: 645))
        view.overlayWidth = 2000
        view.layoutIfNeeded()
        #expect(view.chatPane.frame.width == 927)
        view.overlayEdge = .leading
        view.overlayWidth = 260
        view.layoutIfNeeded()
        #expect(view.chatPane.frame.minX == 12)
        #expect(view.chatPane.frame.width == 260)
    }

    @Test func hidingChatGivesTheWholeWindowToThePicture() {
        let view = stage(.page, size: CGSize(width: 951, height: 669))
        view.hidesChat = true
        view.layoutIfNeeded()
        #expect(isOutOfSight(view.chatPane))
        #expect(view.videoPane.frame == CGRect(x: 0, y: 0, width: 951, height: 669))
    }

}

@Suite struct ChatTickerContentTests {
    private func message(_ text: String, notice: ChannelNotice? = nil, isAction: Bool = false) -> ChatMessage {
        ChatMessage(
            id: "1",
            channelID: "71001",
            timestamp: Date(timeIntervalSince1970: 0),
            author: ChatUser(id: "80000", login: "noodlecat77", displayName: "noodlecat77", color: ChatColor(red: 255, green: 154, blue: 168)),
            fragments: [.text(text)],
            isAction: isAction,
            notice: notice
        )
    }

    @Test func aMessageCarriesItsAuthorAndWords() {
        let content = ChatTickerContent(message: message("that dodge was frame perfect"))
        #expect(content.author == "noodlecat77")
        #expect(content.text == "that dodge was frame perfect")
        #expect(!content.isNotice)
        #expect(content.authorColor?.hexString == "#FF9AA8")
    }

    @Test func aSubscriptionShowsTheSystemLineInsteadOfTheAuthor() {
        let content = ChatTickerContent(message: message(
            "sub",
            notice: ChannelNotice(kind: .sub, systemMessage: "noodlecat77 subscribed with Prime.")
        ))
        #expect(content.author == nil)
        #expect(content.text == "noodlecat77 subscribed with Prime.")
        #expect(content.isNotice)
    }

    @Test func anActionKeepsItsAuthorInTheSameLine() {
        let content = ChatTickerContent(message: message("slides into chat with snacks", isAction: true))
        #expect(content.isAction)
        #expect(content.author == "noodlecat77")
    }
}
