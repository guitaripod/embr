import UIKit

/// The control that says how full-screen video and chat share the window, and changes it: a press
/// steps to the next layout, a long press lists them all, and VoiceOver finds each one as an action.
@MainActor
final class FullscreenChatControl: UIButton {
    static let side: CGFloat = 40

    var onStep: (() -> Void)?
    var onSelect: ((FullscreenChatLayout) -> Void)?
    /// Options the menu offers after the layouts, read each time it opens so they show what is in force.
    var extraMenuElements: (() -> [UIMenuElement])?

    private(set) var layout: FullscreenChatLayout = .page
    private var chatHidden = false

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .glass()
        } else {
            configuration = .plain()
            backgroundColor = Theme.surface.withAlphaComponent(0.72)
        }
        configuration.baseForegroundColor = Theme.primaryText
        configuration.contentInsets = .zero
        configuration.cornerStyle = .capsule
        self.configuration = configuration
        layer.cornerRadius = Self.side / 2
        layer.cornerCurve = .continuous
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side),
            heightAnchor.constraint(equalToConstant: Self.side)
        ])
        addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onStep?()
        }, for: .primaryActionTriggered)
        isPointerInteractionEnabled = true
        showsMenuAsPrimaryAction = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Tells the page when the menu opens and closes, so the chrome stays awake while it is open.
    var onMenuPresented: ((Bool) -> Void)?

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        onMenuPresented?(true)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        onMenuPresented?(false)
    }

    /// Rebuilds the symbol and menu only when what they show changes, so a layout pass while the
    /// menu is open leaves the button where it is.
    func apply(layout: FullscreenChatLayout, chatHidden: Bool) {
        guard menu == nil || layout != self.layout || chatHidden != self.chatHidden else { return }
        self.layout = layout
        self.chatHidden = chatHidden
        setSymbol(chatHidden ? "bubble.left" : layout.symbol)
        accessibilityLabel = String(localized: "Chat Layout")
        accessibilityValue = chatHidden ? String(localized: "Chat hidden") : layout.title
        accessibilityHint = chatHidden
            ? String(localized: "Brings the chat back")
            : String(localized: "Changes how chat and the picture share the screen. Press and hold to pick one.")
        menu = makeMenu()
        accessibilityCustomActions = FullscreenChatLayout.allCases.map { candidate in
            UIAccessibilityCustomAction(name: candidate.title, image: UIImage(systemName: candidate.symbol)) { [weak self] _ in
                self?.onSelect?(candidate)
                return true
            }
        }
    }

    func setSymbol(_ symbol: String) {
        var configuration = configuration ?? .plain()
        configuration.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        )
        self.configuration = configuration
    }

    /// Appears with the page's chrome and leaves with it, taking no taps while it is away.
    func setPresented(_ presented: Bool, animated: Bool) {
        isUserInteractionEnabled = presented
        accessibilityElementsHidden = !presented
        let target: CGFloat = presented ? 1 : 0
        guard target != alpha else { return }
        guard animated, !Motion.reduced else {
            alpha = target
            return
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut]) {
            self.alpha = target
        }
    }

    private func makeMenu() -> UIMenu {
        let layouts: [UIMenuElement] = FullscreenChatLayout.allCases.map { candidate in
            UIAction(
                title: candidate.title,
                image: UIImage(systemName: candidate.symbol),
                state: !chatHidden && candidate == layout ? .on : .off
            ) { [weak self] _ in
                self?.onSelect?(candidate)
            }
        }
        let extras = UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.extraMenuElements?() ?? [])
        }
        return UIMenu(children: layouts + [extras])
    }
}
