import UIKit

extension VideoOverlayView {
    private static let barSpacing: CGFloat = 16
    private static let onSymbol = "captions.bubble.fill"
    private static let offSymbol = "captions.bubble"

    /// The subtitle button. A tap opens its menu, and the controls stay up while it is open.
    static func makeCaptionButton() -> ChromeMenuButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: offSymbol)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        configuration.baseForegroundColor = .white
        let button = ChromeMenuButton(configuration: configuration)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isPointerInteractionEnabled = true
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        button.isHidden = true
        button.accessibilityLabel = SubtitleCopy.title
        button.accessibilityIdentifier = "player.captions"
        return button
    }

    func setCaptions(available: Bool) {
        captionButton.isHidden = !available
        captionButton.onMenuPresented = { [weak self] presented in self?.holdControls(presented) }
        setNeedsLayout()
    }

    func setCaptions(on: Bool) {
        captionButton.configuration?.image = UIImage(systemName: on ? Self.onSymbol : Self.offSymbol)
        captionButton.accessibilityValue = on ? String(localized: "On") : SubtitleCopy.off
    }

    /// The parts of the picture the player's controls take while they are up, each as wide as the player.
    var controlFrames: [CGRect] {
        guard controlsVisible, !isHidden, bounds.height > 0 else { return [] }
        let foot = scrubRow.isHidden ? bottomBar.frame.minY : scrubRow.frame.minY
        let head = topBar.frame.maxY
        return [
            CGRect(x: 0, y: foot, width: bounds.width, height: max(0, bounds.height - foot)),
            CGRect(x: 0, y: 0, width: bounds.width, height: max(0, head)),
        ]
    }

    /// Brings the buttons closer together on a player too narrow for all of them at their usual distance.
    func fitBottomBar() {
        let shown = bottomBar.arrangedSubviews.filter { !$0.isHidden }
        guard shown.count > 1, bottomBar.bounds.width > 0 else { return }
        let taken = shown.dropFirst().reduce(0) { $0 + $1.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width }
        let spacing = min(Self.barSpacing, max(0, ((bottomBar.bounds.width - taken) / CGFloat(shown.count - 1)).rounded(.down)))
        if bottomBar.spacing != spacing { bottomBar.spacing = spacing }
    }
}
