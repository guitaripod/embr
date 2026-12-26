#if DEBUG
import MidgarCore
import MidgarUI
import UIKit

/// Follows the foot composer, the keyboard and the newest line through one opening or closing, frame by frame, from
/// what is really on screen (the presentation layers), so a run ends with numbers for how the move looked: when it
/// began, how far the composer ever stood loose above the keyboard, whether it ever went backwards, and which frames
/// came late. `SHOT_FOOTTRACE=1` traces every tap of `SHOT_FOOTCYCLES`, and `SHOT_FOOTTRACE=2` also logs each frame.
@MainActor
final class ChatFootTrace: NSObject {
    private struct Frame {
        let time: Double
        let composer: CGRect
        let keyboardTop: Double?
        let newestLine: Double?
        let isShown: Bool
    }

    static let shared = ChatFootTrace()
    static var isOn: Bool { ScreenshotRouter.option("FootTrace") != nil }

    private weak var chat: ChatViewController?
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var name = ""
    private var frames: [Frame] = []
    private var keyboardSpoke: [Double] = []
    private var skipsFrame = false

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardSpeaks), name: UIResponder.keyboardWillChangeFrameNotification, object: nil) // duo-audit:ignore only times a trace
    }

    func begin(_ name: String, chat: ChatViewController) {
        finish()
        self.chat = chat
        self.name = name
        frames = []
        keyboardSpoke = []
        began = CACurrentMediaTime()
        note()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = MidgarFrameRate.motion.range(on: chat.view)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private var elapsed: Double { (CACurrentMediaTime() - began) * 1000 }

    @objc private func keyboardSpeaks() {
        guard link != nil else { return }
        skipsFrame = true
        keyboardSpoke.append(elapsed)
    }

    /// The first frame after the keyboard speaks can read layers whose new animations are not committed yet, which
    /// gives places never drawn, so it is left out.
    @objc private func tick() {
        if skipsFrame { skipsFrame = false } else { note() }
        if elapsed > 1000 { finish() }
    }

    private func note() {
        guard let chat, let root = chat.view.window?.layer.presentation(),
              let composer = chat.composer.layer.presentation() else { return }
        let newest = chat.collectionView.cellForItem(at: IndexPath(item: 0, section: 0))?.layer.presentation()
        frames.append(Frame(
            time: elapsed, composer: composer.convert(composer.bounds, to: root),
            keyboardTop: Self.keyboardTop(outside: chat.view.window),
            newestLine: newest.map { Double($0.convert($0.bounds, to: root).maxY) },
            isShown: !chat.composer.isHidden && composer.opacity > 0.01
        ))
    }

    /// Where the keyboard's top edge is drawn right now, read from the view UIKit hosts it in.
    private static func keyboardTop(outside window: UIWindow?) -> Double? {
        let windows = UIApplication.shared.value(forKey: "windows") as? [UIWindow] ?? []
        for other in windows where other !== window {
            guard let host = hosts.lazy.compactMap({ find($0, in: other) }).first, let shown = host.layer.presentation(),
                  let root = other.layer.presentation() else { continue }
            return Double(shown.convert(shown.bounds, to: root).minY)
        }
        return nil
    }

    private static let hosts = ["UIInputSetHostView", "UIKeyboardItemContainerView", "_UIRemoteKeyboardPlaceholderView"]

    private static func find(_ name: String, in view: UIView) -> UIView? {
        if String(describing: type(of: view)) == name { return view }
        return view.subviews.lazy.compactMap { find(name, in: $0) }.first
    }

    private func finish() {
        guard link != nil else { return }
        link?.invalidate()
        link = nil
        let spoke = keyboardSpoke.map { String(format: "%.0f", $0) }.joined(separator: ", ")
        MidgarLog.notice("Foot trace \(name): \(summary()), keyboard spoke at \(spoke) ms", category: .app)
        guard ScreenshotRouter.option("FootTrace") == "2" else { return }
        let lines = frames.map { frame in
            String(format: "%.0f:%.1f/%.1f/%.1f/%.1f", frame.time, frame.composer.minY, frame.composer.maxY,
                   frame.keyboardTop ?? -1, frame.newestLine ?? -1)
        }
        MidgarLog.notice("Foot frames \(name), ms:composer top/composer bottom/keyboard/newest line: \(lines.joined(separator: " "))", category: .app)
    }

    /// Late frames are counted while the composer moves, when a viewer can see them.
    private func summary() -> String {
        guard let first = frames.first, let last = frames.last else { return "no frames" }
        let rises = last.composer.minY < first.composer.minY
        let starts = frames.first { abs($0.composer.minY - first.composer.minY) > 0.5 }?.time ?? 0
        let rests = frames.last { abs($0.composer.minY - last.composer.minY) > 0.5 }?.time ?? 0
        let pace = 1000 / Double(chat?.view.window?.screen.maximumFramesPerSecond ?? 60)
        var backwards = 0.0
        var longest = 0.0
        var late = 0
        for (one, two) in zip(frames, frames.dropFirst()) where one.time >= starts && two.time <= rests {
            let step = Double(two.composer.minY - one.composer.minY)
            backwards = max(backwards, rises ? step : -step)
            longest = max(longest, two.time - one.time)
            if two.time - one.time > pace * 1.5 { late += 1 }
        }
        let loose = frames.lazy.filter(\.isShown).compactMap { frame in
            frame.keyboardTop.map { $0 - Double(frame.composer.maxY) }
        }.max() ?? 0
        return String(format: "moved from %.0f to %.0f ms, %.1f pt loose above the keyboard, %.1f pt backwards, %d late frames on the way, longest %.1f ms",
                      starts, rests, max(0, loose), max(0, backwards), late, longest)
    }
}

extension ChatFootTrace {
    /// Poses and measures the foot of a chat, on a stream's page and in the Chats tab.
    /// `SHOT_CHATBACK=<points>` reads the chat back that far at `SHOT_CHATBACKAT` seconds, to see the lines fade past
    /// the foot, and `SHOT_CHATSEARCH=<text>` looks for that a second and a half later; `SHOT_SENTAHEAD=<seconds>` says
    /// that a message went to the live chat while the list shows the past; `SHOT_FOOTCYCLES=<n>` taps the chat open and
    /// shut n times from `SHOT_FOOTAT` seconds, a tap every `SHOT_FOOTSTEP` seconds, logging `Chat foot tap:` each time,
    /// for a frame watch over the composer's comings and goings, or opens it by a pull with `SHOT_FOOTPULL=1`;
    /// `SHOT_FOOTFINGERS=2` does either with two fingers, which open the emotes;
    /// `SHOT_FOOTTRACE=1` measures each one (`ChatFootTrace`).
    static func pose(_ chat: @escaping @MainActor () -> ChatViewController?) {
        if let points = ScreenshotRouter.option("ChatBack").flatMap(Double.init) {
            let at = ScreenshotRouter.option("ChatBackAt").flatMap(Double.init) ?? 4
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                chat()?.readBackForScreenshot(points: points)
            }
            if let text = ScreenshotRouter.option("ChatSearch") {
                DispatchQueue.main.asyncAfter(deadline: .now() + at + 1.5) { chat()?.searchForScreenshot(text) }
            }
        }
        if let at = ScreenshotRouter.option("SentAhead").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { chat()?.confirmSentAhead() }
        }
        guard let cycles = ScreenshotRouter.option("FootCycles").flatMap(Int.init) else { return }
        let start = ScreenshotRouter.option("FootAt").flatMap(Double.init) ?? 5
        let step = ScreenshotRouter.option("FootStep").flatMap(Double.init) ?? 1.2
        for tap in 0..<(cycles * 2) {
            DispatchQueue.main.asyncAfter(deadline: .now() + start + Double(tap) * step) {
                guard let chat = chat() else { return }
                if ChatFootTrace.isOn { ChatFootTrace.shared.begin("\(tap + 1)", chat: chat) }
                let started = CACurrentMediaTime()
                let pulls = ScreenshotRouter.option("FootPull") == "1" && !chat.composerOpen
                let fingers = ScreenshotRouter.option("FootFingers").flatMap(Int.init) ?? 1
                let outcome = if pulls {
                    chat.pullChatForTesting(fingers: fingers)
                } else if fingers > 1 {
                    chat.openEmotesFromTap() ? "opened" : "closed"
                } else {
                    chat.tapChatForTesting()
                }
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
}
#endif
