import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Keeps a full-screen stage's own chrome (the layout chip and the Overlay card's resize handle) awake for a moment
/// after the viewer last touched or pointed at the window, then lets it fade so nothing sits on the picture. It never
/// fades while something holds it (an open menu, a drag) or while VoiceOver is running.
@MainActor
final class IdleChromeFader: NSObject {
    static let idleDelay: TimeInterval = 1.2

    private(set) var isAwake = true
    var onChange: ((Bool) -> Void)?

    private var sleepWork: DispatchWorkItem?
    private var isHeld = false
    private lazy var touchWatcher = TouchWatchRecognizer { [weak self] in self?.wake() }
    private lazy var hoverWatcher = UIHoverGestureRecognizer(target: self, action: #selector(pointerMoved))

    /// Watches every touch and pointer movement inside the view without taking any of them from its subviews.
    func attach(to view: UIView) {
        view.addGestureRecognizer(touchWatcher)
        view.addGestureRecognizer(hoverWatcher)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(voiceOverChanged),
            name: UIAccessibility.voiceOverStatusDidChangeNotification,
            object: nil
        )
    }

    @objc private func voiceOverChanged() {
        wake()
    }

    /// Shows the chrome and starts the idle clock again.
    func wake() {
        sleepWork?.cancel()
        sleepWork = nil
        setAwake(true)
        guard !isHeld, !UIAccessibility.isVoiceOverRunning else { return }
        let work = DispatchWorkItem { [weak self] in self?.setAwake(false) }
        sleepWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleDelay, execute: work)
    }

    /// Keeps the chrome up for as long as something is using it, and starts the idle clock once it lets go.
    func hold(_ held: Bool) {
        isHeld = held
        wake()
    }

    private func setAwake(_ awake: Bool) {
        guard awake != isAwake else { return }
        isAwake = awake
        onChange?(awake)
    }

    @objc private func pointerMoved(_ recognizer: UIHoverGestureRecognizer) {
        wake()
    }
}

/// Reports each touch that lands in its view and then steps aside at once, so the touch carries on to whatever it
/// was meant for: a scroll, a button, the player's own taps.
@MainActor
final class TouchWatchRecognizer: UIGestureRecognizer {
    private let onTouch: () -> Void

    init(onTouch: @escaping () -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch()
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}
