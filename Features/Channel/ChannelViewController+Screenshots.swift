#if DEBUG
import UIKit
import EmbrCore
import MidgarCore
import MidgarUI

extension ChannelViewController {
    /// `SHOT_CHATBACK=<points>` reads the chat back that far at `SHOT_CHATBACKAT` seconds, to see the lines fade past
    /// the foot, and `SHOT_CHATSEARCH=<text>` looks for that a second and a half later; `SHOT_SENTAHEAD=<seconds>` says
    /// that a message went to the live chat while the list shows the past; `SHOT_FOOTCYCLES=<n>` taps the chat open and
    /// shut n times from `SHOT_FOOTAT` seconds, a tap every `SHOT_FOOTSTEP` seconds, logging `Chat foot tap:` each time,
    /// for a frame watch over the composer's comings and goings, or opens it by a pull with `SHOT_FOOTPULL=1`;
    /// `SHOT_FOOTTRACE=1` measures each one (`ChatFootTrace`).
    private func poseChatFootForScreenshot() {
        if let points = ScreenshotRouter.option("ChatBack").flatMap(Double.init) {
            let at = ScreenshotRouter.option("ChatBackAt").flatMap(Double.init) ?? 4
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
                self?.chatController?.readBackForScreenshot(points: points)
            }
            if let text = ScreenshotRouter.option("ChatSearch") {
                DispatchQueue.main.asyncAfter(deadline: .now() + at + 1.5) { [weak self] in self?.chatController?.searchForScreenshot(text) }
            }
        }
        if let at = ScreenshotRouter.option("SentAhead").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in self?.chatController?.confirmSentAhead() }
        }
        guard let cycles = ScreenshotRouter.option("FootCycles").flatMap(Int.init) else { return }
        let start = ScreenshotRouter.option("FootAt").flatMap(Double.init) ?? 5
        let step = ScreenshotRouter.option("FootStep").flatMap(Double.init) ?? 1.2
        for tap in 0..<(cycles * 2) {
            DispatchQueue.main.asyncAfter(deadline: .now() + start + Double(tap) * step) { [weak self] in
                guard let chat = self?.chatController else { return }
                if ChatFootTrace.isOn { ChatFootTrace.shared.begin("\(tap + 1)", chat: chat) }
                let started = CACurrentMediaTime()
                let pulls = ScreenshotRouter.option("FootPull") == "1" && !chat.composerOpen
                let outcome = pulls ? chat.pullChatForTesting() : chat.tapChatForTesting()
                let spent = (CACurrentMediaTime() - started) * 1000
                MidgarLog.notice(String(format: "Chat foot tap %d: %@ in %.1f ms on the main thread", tap + 1, outcome, spent), category: .app)
                if tap == cycles * 2 - 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        MidgarFrameWatch.shared.report("over \(cycles) chat foot cycles")
                    }
                }
            }
        }
    }

    /// `SHOT_BEAM=<preset>` shows a beam in memory only, as a member's own, or as today's taste with
    /// `SHOT_BEAMWORN=1`; `SHOT_BEAMSURGE=<seconds>` sweeps it as a sub would; `SHOT_BEAMSHEET=<seconds>` opens its
    /// sheet (`SHOT_BEAMTEMPLATE`, `SHOT_BEAMSCROLL` pose the sheet).
    private func poseBeamForScreenshot() {
        if let id = ScreenshotRouter.option("Beam"), let beam = ChatBeam.template(id: id) {
            ChatBeamStore.shared.poseForScreenshots(beam, wornOn: ScreenshotRouter.option("BeamWorn") == "1" ? self : nil)
        }
        if let at = ScreenshotRouter.option("BeamSurge").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
                self?.chatController?.beamView?.surge()
            }
        }
        if let at = ScreenshotRouter.option("BeamSheet").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
                self?.presentBeamSheet()
            }
        }
    }

    func applyScreenshotPose() {
        poseBeamForScreenshot()
        if let keyboard = ScreenshotRouter.option("Keyboard") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                self?.chatController?.raiseKeyboardForScreenshot(emotes: keyboard.hasPrefix("emotes"), raised: keyboard == "emotesraised")
            }
            let draft = ScreenshotRouter.option("Draft")
            let replies = ScreenshotRouter.option("Reply") == "1"
            if draft != nil || replies {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { [weak self] in
                    self?.chatController?.composeForScreenshot(draft: draft, reply: replies)
                }
            }
        }
        stepFullscreenLayoutsForScreenshot()
        poseEventCardForScreenshot()
        poseChatFootForScreenshot()
        if let expanded = ScreenshotRouter.option("InfoExpanded") {
            infoView.setExpanded(expanded == "1", animated: false)
        }
        if let seconds = ScreenshotRouter.option("LeaveFullscreenAt").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                guard let self else { return }
                self.videoController?.toggleFullscreen()
                guard let scene = self.view.window?.windowScene else { return }
                OrientationCoordinator.rotate(scene, to: .portrait)
            }
        }
        let pose = ScreenshotHarness.channelPose
        guard pose != .normal else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self else { return }
            switch pose {
            case .audio: self.videoController?.setAudioOnly(true)
            case .chat: self.setChatOnly(true)
            case .fullscreen: self.enterFullscreenForScreenshot()
            case .fullscreenChat:
                self.enterFullscreenForScreenshot()
                self.poseOverlayChatForScreenshot()
                if let posed = ScreenshotRouter.option("FullscreenChat") {
                    if posed == "hidden" {
                        self.setFullscreenChatChatHidden(true)
                    } else if let layout = FullscreenChatLayout(rawValue: posed) {
                        self.setFullscreenChatLayout(layout)
                    }
                } else if !self.isFullscreenChatVisible {
                    self.toggleFullscreenChat()
                }
            case .normal: break
            }
        }
    }

    /// A phone already held sideways opens the stream in full screen by itself.
    private func enterFullscreenForScreenshot() {
        guard !isFullscreen else { return }
        videoController?.toggleFullscreen()
    }

    /// Acts on the poll or prediction card for a capture: `SHOT_EVENTCARD=open|pill|hide|detail` (comma-separated for
    /// several, one every `SHOT_EVENTSTEP` seconds, 2 by default) from `SHOT_EVENTAT` seconds after the page opens (5).
    private func poseEventCardForScreenshot() {
        guard let actions = ScreenshotRouter.option("EventCard") else { return }
        let start = ScreenshotRouter.option("EventAt").flatMap(Double.init) ?? 5
        let step = ScreenshotRouter.option("EventStep").flatMap(Double.init) ?? 2
        for (index, action) in actions.split(separator: ",").enumerated() {
            events.pose(String(action), after: start + Double(index) * step)
        }
    }

    /// Poses the Overlay card's backdrop (`-screenshotOverlayOpacity 0.5`), message box (`-screenshotOverlayComposer 0`),
    /// edge (`-screenshotOverlaySide leading`) and width (`-screenshotOverlayWidth wide`).
    private func poseOverlayChatForScreenshot() {
        let opacity = ScreenshotRouter.option("OverlayOpacity").flatMap(Double.init).flatMap(OverlayChatBackdrop.init(rawValue:))
        let composer = ScreenshotRouter.option("OverlayComposer").map { $0 != "0" }
        let edge = ScreenshotRouter.option("OverlaySide").flatMap(OverlayChatEdge.init(rawValue:))
        let size = ScreenshotRouter.option("OverlayWidth").flatMap(OverlayChatSize.init(rawValue:))
        store.update { settings in
            if let opacity { settings.overlayChatOpacity = opacity == .glass ? nil : opacity.rawValue }
            if let composer { settings.overlayChatComposer = composer ? nil : false }
            if let edge { settings.overlayChatSide = edge == .trailing ? nil : edge.rawValue }
            if let size { settings.overlayChatWidth = size == .standard ? nil : size.rawValue }
        }
    }

    /// Walks the full-screen stage through the layouts named by `-screenshotStepLayouts glass,ticker,page`, one every
    /// 0.7 s from `-screenshotStepAt <seconds>`, the way a viewer taps the chip, so a capture that turns the phone back
    /// upright afterwards checks what every layout leaves behind.
    private func stepFullscreenLayoutsForScreenshot() {
        guard let names = ScreenshotRouter.option("StepLayouts") else { return }
        let start = ScreenshotRouter.option("StepAt").flatMap(Double.init) ?? 6
        let layouts = names.split(separator: ",").compactMap { FullscreenChatLayout(rawValue: String($0)) }
        for (index, layout) in layouts.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + start + Double(index) * 0.7) { [weak self] in
                self?.setFullscreenChatLayout(layout)
            }
        }
    }

    /// A DEBUG capture can pose a signed-in viewer (`-screenshotChatAs <login>`) so the composer and keyboard show.
    static var posedChatUser: AuthenticatedUser? {
        ScreenshotRouter.option("ChatAs").map { AuthenticatedUser(id: "posed-\($0)", login: $0, displayName: $0, scopes: []) }
    }
}
#endif
