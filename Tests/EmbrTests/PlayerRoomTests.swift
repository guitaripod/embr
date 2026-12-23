import Testing
import UIKit

@testable import Embr

/// The player's buttons and notices in rooms as narrow as the picture beside a chat card on a folded phone's side.
@MainActor
@Suite struct PlayerRoomTests {
    private nonisolated static let widths = Array(stride(from: CGFloat(250), through: 700, by: 25))
    /// How wide the system draws the AirPlay button's mark.
    private static let routeMark: CGFloat = 26

    private func laidOut(width: CGFloat, cover: PictureCover = PictureCover()) -> VideoOverlayView {
        let overlay = VideoOverlayView()
        overlay.frame = CGRect(x: 0, y: 0, width: width, height: 300)
        overlay.speedButton.isHidden = false
        overlay.setCaptions(available: true)
        overlay.room.setCover(cover)
        for _ in 0 ..< 3 {
            overlay.setNeedsLayout()
            overlay.layoutIfNeeded()
        }
        return overlay
    }

    private func marks(of overlay: VideoOverlayView) -> [CGRect] {
        overlay.bottomBar.arrangedSubviews.dropFirst().filter { !$0.isHidden }.map { button in
            guard let mark = (button as? UIButton)?.imageView else {
                return overlay.convert(button.bounds.insetBy(dx: (button.bounds.width - Self.routeMark) / 2, dy: 5), from: button)
            }
            return overlay.convert(mark.bounds, from: mark)
        }
    }

    private func check(_ overlay: VideoOverlayView) {
        let marks = marks(of: overlay), room = overlay.room.layoutFrame
        #expect(marks.count == 7)
        for mark in marks {
            #expect(mark.width > 10)
            #expect(room.contains(mark), "\(mark) in \(room)")
        }
        for (one, next) in zip(marks, marks.dropFirst()) {
            #expect(one.maxX < next.minX, "\(one) and \(next)")
        }
    }

    @Test(arguments: widths) func everyButtonStandsInTheRoomAndApart(width: CGFloat) {
        check(laidOut(width: width))
    }

    @Test(arguments: widths.dropFirst()) func theyKeepClearOfAChatCard(free: CGFloat) {
        for cover in [PictureCover(left: 0, right: 300, free: free), PictureCover(left: 300, right: 0, free: free)] {
            let overlay = laidOut(width: free + 300, cover: cover)
            check(overlay)
            #expect(overlay.room.layoutFrame.minX >= cover.left && overlay.room.layoutFrame.maxX <= overlay.bounds.width - cover.right)
        }
    }

    @Test func theyTakeTheWholePlayerBesideACardThatLeavesThemNoRoom() {
        let overlay = laidOut(width: 500, cover: PictureCover(left: 0, right: 300, free: 200))
        check(overlay)
        #expect(overlay.room.layoutFrame.width == 500)
    }

    @Test(arguments: [UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 84), UIEdgeInsets(top: 0, left: 84, bottom: 0, right: 0)])
    func thePlayButtonStandsInTheMiddleOfThePictureBesideAColumnOfButtons(insets: UIEdgeInsets) throws {
        let page = UIViewController(), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669)), overlay = VideoOverlayView()
        page.additionalSafeAreaInsets = insets
        window.rootViewController = page
        window.isHidden = false
        defer { window.isHidden = true }
        overlay.frame = page.view.bounds
        page.view.addSubview(overlay)
        window.layoutIfNeeded()
        try #require(max(overlay.safeAreaInsets.left, overlay.safeAreaInsets.right) >= 84)
        #expect(abs(overlay.playPauseButton.frame.midX - 475.5) < 1)
        #expect(abs(overlay.rewind.back.frame.midX + overlay.rewind.forward.frame.midX - 951) < 2)
        #expect(overlay.room.layoutFrame.width < 951 - 83)
        overlay.room.setCover(PictureCover(right: 300, free: 500))
        overlay.layoutIfNeeded()
        #expect(abs(overlay.playPauseButton.frame.midX - overlay.room.layoutFrame.midX) < 1)
        #expect(overlay.playPauseButton.frame.midX < 400)
        #expect(abs((overlay.rewind.back.frame.midX + overlay.rewind.forward.frame.midX) / 2 - overlay.room.layoutFrame.midX) < 1)
        overlay.room.setCover(PictureCover())
        overlay.layoutIfNeeded()
        #expect(abs(overlay.playPauseButton.frame.midX - 475.5) < 1)
    }

    @Test func theyAreBackAtTheirUsualDistanceOnceThereIsRoom() {
        let overlay = laidOut(width: 700), usual = marks(of: overlay)
        #expect(overlay.bottomBar.spacing == 16)
        for width in [250, 700] as [CGFloat] {
            overlay.frame.size.width = width
            for _ in 0 ..< 3 {
                overlay.setNeedsLayout()
                overlay.layoutIfNeeded()
            }
            #expect((marks(of: overlay) == usual) == (width == 700))
        }
    }

    private func pill(_ text: String) -> PlayerPill {
        let pill = PlayerPill()
        pill.show(.init(text: text, symbol: "captions.bubble", isAction: true))
        return pill
    }

    @Test func wordsThatFitStandOnOneLine() {
        let pill = pill("Subtitles are on their way"), size = pill.fitted(in: 400)
        #expect(size.width < 300)
        #expect(size == pill.fitted(in: 700))
    }

    @Test(arguments: [180, 220, 260, 300, 340] as [CGFloat]) func longerOnesWrapAndNoneIsCut(width: CGFloat) throws {
        let line = pill("Subtitles").fitted(in: 400).height
        let pill = pill("Subtitles on mobile data, about 72 MB an hour more. Tap to turn them on"), size = pill.fitted(in: width)
        #expect(size.width <= width)
        #expect(size.height > line + 10)
        pill.frame = CGRect(origin: .zero, size: size)
        pill.layoutIfNeeded()
        let label = try #require(pill.titleLabel)
        let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
        #expect(label.bounds.height > 0 && needed.height <= label.bounds.height + 1)
        #expect(label.numberOfLines == 0 || label.numberOfLines > 1)
    }
}
