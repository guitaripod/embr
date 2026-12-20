import UIKit
import EmbrCore

/// The beam sheet's picture of a chat: the chat's newest messages resting over the beam, as at the foot of a stream,
/// with messages arriving every second or so to flare it. A tap lands a sub on it, so the sweep can be seen too. The
/// beam lies over the messages here, since the preview's own page is opaque; in a chat it lies under them.
final class ChatBeamPreview: UIView {
    static let height: CGFloat = 196

    private let messages: ChatStylePreview
    private let beam = ChatBeamView()
    private var arrivals: Timer?
    private var shown = ChatBeam.standard

    init(messages: [ChatMessage], catalog: EmoteCatalog) {
        self.messages = ChatStylePreview(messages: messages, catalog: catalog)
        super.init(frame: .zero)
        backgroundColor = Theme.surface
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        clipsToBounds = true
        layer.borderWidth = 1
        layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.layer.borderColor = UIColor.separator.resolvedColor(with: self.traitCollection).cgColor
        }
        self.messages.translatesAutoresizingMaskIntoConstraints = false
        self.messages.layer.cornerRadius = 0
        addSubview(self.messages)
        beam.translatesAutoresizingMaskIntoConstraints = false
        addSubview(beam)
        NSLayoutConstraint.activate([
            beam.leadingAnchor.constraint(equalTo: leadingAnchor),
            beam.trailingAnchor.constraint(equalTo: trailingAnchor),
            beam.bottomAnchor.constraint(equalTo: bottomAnchor),
            beam.heightAnchor.constraint(equalToConstant: ChatMetrics.beamStage),
            self.messages.leadingAnchor.constraint(equalTo: leadingAnchor),
            self.messages.trailingAnchor.constraint(equalTo: trailingAnchor),
            self.messages.topAnchor.constraint(equalTo: topAnchor),
            self.messages.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -ChatMetrics.footRoom),
        ])
        self.messages.show(.plain)
        isAccessibilityElement = true
        accessibilityTraits = [.image, .button]
        accessibilityHint = String(localized: "Double-tap to see the beam greet a new subscriber.")
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ next: ChatBeam) {
        shown = next
        beam.show(next)
        accessibilityLabel = String(localized: "Chat beam preview: \(next.title), \(next.form.title)")
    }

    func surge() {
        beam.surge()
    }

    @objc private func tapped() {
        Haptics.impact(.light)
        beam.surge()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        arrivals?.invalidate()
        arrivals = nil
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        scheduleArrival()
    }

    /// Messages land at a lively chat's pace, a few at a time now and then, so the beam's flare reads as a chat's.
    private func scheduleArrival() {
        let wait = Double.random(in: 0.35...1.3)
        arrivals = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window != nil else { return }
                self.beam.note(messages: Int.random(in: 0...9) == 0 ? 4 : 1)
                self.scheduleArrival()
            }
        }
    }
}
