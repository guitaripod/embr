import EmbrCore
import UIKit

extension VideoOverlayView {
    private static let barSpacing: CGFloat = 16
    static let barMargin: CGFloat = 12
    /// How much clear edge a button of the bottom bar has beside its mark, and how much the AirPlay button has.
    private static let buttonEdge: CGFloat = 12
    private static let routeEdge: CGFloat = 5
    private static let routeMark: CGFloat = 26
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
        writtenOverMiddle = written
        guard placeMiddle(), controlsVisible, window != nil else { return }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) { self.layoutIfNeeded() }
    }

    /// Puts the play button and the skips in the middle of the picture, or as far above it as a low picture's scrub bar and
    /// what is written there ask for. Says whether they have to move.
    @discardableResult
    func placeMiddle() -> Bool {
        guard bounds.height > 0 else { return false }
        let head = namesExternal ? topBar.frame.maxY : safeAreaInsets.top + topInset
        let foot = (scrubRow.isHidden ? bottomBar : scrubRow).frame.minY
        let buttons = bounds.midY - Self.middleHalf ... bounds.midY + Self.middleHalf
        let written = rewind.missed.content == nil ? writtenOverMiddle.map { $0.minY ... $0.maxY } : nil
        let step = SubtitleRoom.step(of: buttons, clearOf: written, within: head ... max(head, foot)).rounded()
        guard step != middleStep.constant else { return false }
        middleStep.constant = step
        return true
    }

    /// Brings the buttons closer together on a player too narrow for all of them at their usual distance: first they give up
    /// what is between them, then the clear edges beside their marks.
    func fitBottomBar() {
        let shown = bottomBar.arrangedSubviews.dropFirst().filter { !$0.isHidden }, width = room.layoutFrame.width - 2 * Self.barMargin
        guard !shown.isEmpty, width > 0 else { return }
        func taken(edge: CGFloat) -> CGFloat { shown.reduce(0) { $0 + Self.width(of: $1, edge: edge) } }
        let edge = stride(from: Self.buttonEdge, to: 1, by: -1).first { taken(edge: $0) <= width } ?? 1
        let spacing = min(Self.barSpacing, max(0, ((width - taken(edge: edge)) / CGFloat(shown.count)).rounded(.down)))
        for case let button as UIButton in shown where button.configuration?.contentInsets.leading != edge {
            button.configuration?.contentInsets.leading = edge
            button.configuration?.contentInsets.trailing = edge
            button.invalidateIntrinsicContentSize()
        }
        routeWidth.constant = Self.width(of: routeSlot, edge: edge)
        if bottomBar.spacing != spacing { bottomBar.spacing = spacing }
    }

    /// How wide a part of the bottom bar is with this much clear edge on either side of its mark.
    private static func width(of part: UIView, edge: CGFloat) -> CGFloat {
        guard let button = part as? UIButton, let insets = button.configuration?.contentInsets else { return routeMark + 2 * min(edge, routeEdge) }
        return button.intrinsicContentSize.width - insets.leading - insets.trailing + 2 * edge
    }
}
