import UIKit

/// The small capsule at the foot of a chat whose picture is back in the stream. It says whether the messages are from the
/// moment on the picture or live, and changes over between the two.
@MainActor
final class PastChatPill: UIButton {
    enum Shown {
        case past, live
    }

    var onChoose: ((Shown) -> Void)?
    var onGoLive: (() -> Void)?
    /// Hidden while the new-messages pill holds the same spot.
    var givesWay = false {
        didSet { if givesWay != oldValue { render() } }
    }
    private(set) var shown: Shown?

    init() {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.plain()
        configuration.cornerStyle = .capsule
        configuration.background.visualEffect = UIBlurEffect(style: .systemThickMaterial)
        configuration.baseForegroundColor = Theme.primaryText
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 14)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
            return attributes
        }
        self.configuration = configuration
        maximumContentSizeCategory = .extraExtraLarge
        showsMenuAsPrimaryAction = true
        isHidden = true
        accessibilityIdentifier = "chat.past"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Nil takes the pill away.
    func show(_ shown: Shown?) {
        guard shown != self.shown else { return }
        self.shown = shown
        if let shown {
            let isPast = shown == .past
            configuration?.title = isPast ? String(localized: "Chat Replay") : String(localized: "Live Chat")
            configuration?.image = UIImage(systemName: isPast ? "clock.arrow.circlepath" : "dot.radiowaves.left.and.right")?
                .withTintColor(isPast ? Theme.accent : Theme.liveDot, renderingMode: .alwaysOriginal)
            menu = choices(from: shown)
        }
        render()
    }

    private func choices(from shown: Shown) -> UIMenu {
        let change = shown == .past
            ? UIAction(title: String(localized: "Show Live Chat"), image: UIImage(systemName: "bubble.left.and.bubble.right")) { [weak self] _ in self?.onChoose?(.live) }
            : UIAction(title: String(localized: "Show Chat Replay"), image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in self?.onChoose?(.past) }
        let live = UIAction(title: String(localized: "Back to Live"), image: UIImage(systemName: "forward.end")) { [weak self] _ in self?.onGoLive?() }
        let title = shown == .past ? String(localized: "These messages were written at the moment you're watching.") : String(localized: "These messages are ahead of the moment you're watching.")
        return UIMenu(title: title, children: [change, live])
    }

    private func render() {
        let visible = shown != nil && !givesWay
        guard isHidden == visible else { return }
        guard window != nil, !Motion.reduced else {
            isHidden = !visible
            alpha = 1
            return
        }
        if visible {
            isHidden = false
            alpha = 0
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = visible ? 1 : 0
        } completion: { _ in
            if self.shown == nil || self.givesWay { self.isHidden = true }
        }
    }
}
