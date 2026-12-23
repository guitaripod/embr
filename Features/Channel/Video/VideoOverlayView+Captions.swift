import EmbrCore
import UIKit

extension VideoOverlayView {
    private static let barSpacing: CGFloat = 16
    private static let onSymbol = "captions.bubble.fill"
    private static let offSymbol = "captions.bubble"
    /// Half as tall as the play button looks.
    private static let middleHalf: CGFloat = 19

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

    /// The parts of the picture the player's controls take when they are up, at its head and its foot, each as wide as the
    /// player.
    var controlFrames: [CGRect] {
        guard !isHidden, bounds.height > 0 else { return [] }
        let foot = scrubRow.isHidden ? bottomBar.frame.minY : scrubRow.frame.minY
        let head = topBar.frame.maxY
        return [
            CGRect(x: 0, y: foot, width: bounds.width, height: max(0, bounds.height - foot)),
            CGRect(x: 0, y: 0, width: bounds.width, height: max(0, head)),
        ]
    }

    /// Has the play button and the skips step aside for what is written over the middle of the picture, in this view's own
    /// coordinates, before they come up and while they are.
    func keepMiddleClear(of written: CGRect?) {
        var step: CGFloat = 0
        if let written, rewind.missed.content == nil {
            let head = namesExternal ? topBar.frame.maxY : safeAreaInsets.top + topInset
            let foot = (scrubRow.isHidden ? bottomBar : scrubRow).frame.minY
            let buttons = bounds.midY - Self.middleHalf ... bounds.midY + Self.middleHalf
            step = SubtitleRoom.step(of: buttons, clearOf: written.minY ... written.maxY, within: head ... max(head, foot)).rounded()
        }
        guard step != middleStep.constant else { return }
        middleStep.constant = step
        guard controlsVisible, window != nil else { return }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) { self.layoutIfNeeded() }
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
