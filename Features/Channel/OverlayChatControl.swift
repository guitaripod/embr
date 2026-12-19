import UIKit

/// The button that opens the Overlay chat card's choices over a full-screen VOD.
@MainActor
final class OverlayChatControl: UIButton {
    static let side: CGFloat = 40

    var menuElements: (() -> [UIMenuElement])?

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
        configuration.image = UIImage(
            systemName: "rectangle.on.rectangle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        )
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
        accessibilityLabel = String(localized: "Overlay Chat")
        isPointerInteractionEnabled = true
        showsMenuAsPrimaryAction = true
        menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.menuElements?() ?? [])
            }
        ])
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
}
