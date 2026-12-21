import UIKit

/// A short line in a capsule at the top of the full-screen stage that says what Embr just did for the viewer, such as
/// bringing back the layout they picked for this channel, then leaves on its own. VoiceOver reads it as it appears.
@MainActor
final class FullscreenNoticeView: UIView {
    private let label = UILabel()
    private var hideWork: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        alpha = 0
        layer.cornerCurve = .continuous
        let background = makeBackground()
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.numberOfLines = 2
        label.textAlignment = .center
        addSubview(label)
        isAccessibilityElement = true
        accessibilityIdentifier = "fullscreen.notice"
        accessibilityTraits = .staticText
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: topAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var text: String? { label.text }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.height / 2, 22)
        subviews.first?.layer.cornerRadius = layer.cornerRadius
    }

    /// Shows the line for a few seconds, replacing any line still showing.
    func show(_ text: String, for duration: TimeInterval = 3.2) {
        hideWork?.cancel()
        label.text = text
        accessibilityLabel = text
        superview?.bringSubviewToFront(self)
        animate(to: 1)
        UIAccessibility.post(notification: .announcement, argument: text)
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func dismiss() {
        hideWork?.cancel()
        hideWork = nil
        animate(to: 0)
    }

    private func animate(to target: CGFloat) {
        guard target != alpha else { return }
        guard !Motion.reduced, window != nil else {
            alpha = target
            return
        }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.alpha = target
        }
    }

    /// Liquid Glass where the system has it, a dark film elsewhere, so the white line reads over any picture.
    private func makeBackground() -> UIView {
        if Glass.isAvailable {
            let glass = Glass.view()
            glass.overrideUserInterfaceStyle = .dark
            glass.clipsToBounds = true
            glass.layer.cornerCurve = .continuous
            return glass
        }
        let film = UIView()
        film.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        film.clipsToBounds = true
        film.layer.cornerCurve = .continuous
        return film
    }
}
