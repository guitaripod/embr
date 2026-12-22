import UIKit

/// What a live stream's scrub bar shows.
struct RewindDisplay: Equatable {
    /// How many seconds back the stream can be gone.
    var furthest: Double
    /// How far behind live the picture is; nil while it is live.
    var behind: Double?
}

/// The parts of the player's controls that move the picture: ten seconds either way beside the play button, the way back
/// to live at the end of a live stream's scrub bar, and what stands in the middle of the picture while the viewer scrubs.
@MainActor
final class RewindControls {
    let back = ChromeMenuButton(configuration: RewindControls.skip("gobackward.10"))
    let forward = UIButton(configuration: RewindControls.skip("goforward.10"))
    let live = UIButton(configuration: RewindControls.liveConfiguration)
    let card = ScrubCard()
    /// The part a pause made the viewer miss, offered once the stream goes on.
    let missed = PlayerPill()
    var missedWork: DispatchWorkItem?
    var display: RewindDisplay?
    /// How far back the bar reached when the viewer took hold of it, which it keeps until they let go.
    var furthestWhileScrubbing: Double = 0
    var isAtLiveEnd = false

    /// This close to its end the bar means live.
    static let liveEnd: Double = 5
    /// Nothing is offered to go back in before this much is there.
    static let least: Double = 10

    /// "2 minutes, 31 seconds behind live", for VoiceOver.
    var spokenPosition: String { Self.spoken(display?.behind) }

    static func spoken(_ behind: Double?) -> String {
        guard let behind else { return String(localized: "Live") }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = behind >= 3600 ? [.hour, .minute] : [.minute, .second]
        return String(localized: "\(formatter.string(from: behind.rounded()) ?? "") behind live")
    }

    private static func skip(_ symbol: String) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 23, weight: .semibold))
        configuration.baseForegroundColor = .white
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        return configuration
    }

    private static var liveConfiguration: UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 7, weight: .bold))
        configuration.imagePadding = 5
        configuration.titleLineBreakMode = .byClipping
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 9)
        configuration.attributedTitle = AttributedString(String(localized: "LIVE"), attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12, weight: .bold)]))
        configuration.baseForegroundColor = .white
        return configuration
    }
}

/// A scrub bar whose steps for VoiceOver are the player's own instead of a tenth of the track, which is minutes on a long
/// stream.
final class ScrubSlider: UISlider {
    var onStep: ((_ forward: Bool) -> Void)?

    override func accessibilityIncrement() {
        if let onStep { onStep(true) } else { super.accessibilityIncrement() }
    }

    override func accessibilityDecrement() {
        if let onStep { onStep(false) } else { super.accessibilityDecrement() }
    }
}

/// Where in the stream the viewer's finger is, and what was being said there when Embr has heard it.
final class ScrubCard: UIView {
    private let time = UILabel()
    private let line = UILabel()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        alpha = 0
        backgroundColor = UIColor.black.withAlphaComponent(0.62)
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        time.font = .monospacedDigitSystemFont(ofSize: 26, weight: .bold)
        line.font = .systemFont(ofSize: 15, weight: .medium)
        line.numberOfLines = 2
        for label in [time, line] {
            label.textColor = .white
            label.textAlignment = .center
        }
        let stack = UIStackView(arrangedSubviews: [time, line])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(time text: String, line spoken: String?) {
        time.text = text
        line.text = spoken
        line.isHidden = spoken == nil
        guard alpha < 1 else { return }
        UIView.animate(withDuration: 0.15) { self.alpha = 1 }
    }

    func hide() {
        UIView.animate(withDuration: 0.2) { self.alpha = 0 }
    }
}
