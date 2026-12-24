import EmbrCore
import Testing
import UIKit

@testable import Embr

@MainActor
@Suite struct OverlayResponsivenessTests {
    @Test func controlsAndTheirContentsCountAsControls() {
        let host = UIView()
        let button = UIButton(type: .system)
        let label = UILabel()
        button.addSubview(label)
        host.addSubview(button)
        let slider = UISlider()
        host.addSubview(slider)
        #expect(UITouch.isOnControl(button))
        #expect(UITouch.isOnControl(label))
        #expect(UITouch.isOnControl(slider))
        #expect(!UITouch.isOnControl(host))
        #expect(!UITouch.isOnControl(nil))
    }

    @Test func thePlayersOwnGesturesNeverDelayOrClaimAButton() {
        let overlay = VideoOverlayView()
        let taps = (overlay.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }
        #expect(taps.count == 2)
        for tap in taps {
            #expect(!tap.cancelsTouchesInView)
            #expect(!tap.delaysTouchesEnded)
            #expect(tap.delegate === overlay)
        }
        let player = MuteRecordingPlayer()
        let video = VideoViewController(source: .live(login: "lumenfox"), player: player, active: false)
        #expect(!video.swipeDown.delaysTouchesEnded)
    }

    @Test func theLiveMarkRestsWhileTheControlsAreAway() {
        let overlay = VideoOverlayView()
        overlay.setLive(true)
        overlay.setPlaying(true)
        overlay.showControls(thenHide: false)
        #expect(overlay.liveMarkMoves == !Motion.reduced)
        overlay.hideControls()
        #expect(!overlay.liveMarkMoves)
        overlay.showControls(thenHide: false)
        #expect(overlay.liveMarkMoves == !Motion.reduced)
        overlay.setPlaying(false)
        #expect(!overlay.liveMarkMoves)
    }

    @Test func theFullscreenStageGesturesNeverDelayAButton() {
        let channel = ChannelInfo(
            id: "1",
            broadcasterLogin: "lumenfox",
            broadcasterName: "Lumen Fox",
            gameID: "",
            gameName: "",
            title: "",
            language: "",
            tags: [],
            isLive: true
        )
        let controller = ChannelViewController(channel: channel)
        let gestures = [controller.chatOverlayDoubleTap, controller.fullscreenFocusTap]
        for gesture in gestures {
            #expect(!gesture.cancelsTouchesInView)
            #expect(!gesture.delaysTouchesEnded)
            #expect(gesture.delegate === controller)
        }
        #expect(controller.chatOverlayDoubleTap.numberOfTapsRequired == 2)
    }
}
