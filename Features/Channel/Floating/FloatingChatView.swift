import EmbrCore
import UIKit

/// A few lines of chat drawn by the chat's own renderer, the newest at the bottom: a new one pushes the others up and out
/// under a soft edge. Nothing in it is tapped; it belongs to the player it stands in.
@MainActor
final class FloatingChatView: UIView {
    private struct Line {
        let message: ChatMessage
        let cell: MessageCell
        let height: CGFloat
    }

    private static let letters: ClosedRange<CGFloat> = 13...20
    private static let edge: CGFloat = 14

    private let images: ImageLoading
    private let animator = EmoteAnimator()
    private let viewer: () -> String?
    private let catalogs: () -> (EmoteCatalog, BadgeCatalog)
    private let edgeMask = CAGradientLayer()
    private let emptyLabel = UILabel()
    private var messages: [ChatMessage] = []
    private var lines: [Line] = []
    private var spare: [MessageCell] = []
    private var drawnWidth: CGFloat = 0
    private var drawnLetters: CGFloat = 0

    init(images: ImageLoading = AppContainer.shared.images, viewer: @escaping () -> String?, catalogs: @escaping () -> (EmoteCatalog, BadgeCatalog)) {
        self.images = images
        self.viewer = viewer
        self.catalogs = catalogs
        super.init(frame: .zero)
        clipsToBounds = true
        isUserInteractionEnabled = false
        edgeMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        layer.mask = edgeMask
        emptyLabel.text = String(localized: "Waiting for messages…")
        emptyLabel.font = .preferredFont(forTextStyle: .footnote)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = Theme.secondaryText
        emptyLabel.textAlignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ChatMetrics.edge),
            emptyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ChatMetrics.edge),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .updatesFrequently]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Emotes stand still while the player is folded over the chat.
    var isResting = false {
        didSet { animator.isPaused = isResting }
    }

    /// The room a few lines take at the viewer's own chat size, held to what still leaves the player a player.
    static func height(of rows: Int) -> CGFloat {
        let font = SettingsStore.shared.current.chatMessageFont.font(ofSize: letterSize)
        return (CGFloat(rows) * (font.lineHeight + ChatMetrics.rowVertical * 2)).rounded(.up)
    }

    private static var letterSize: CGFloat {
        min(max(SettingsStore.shared.current.chatMessageFontSize, letters.lowerBound), letters.upperBound)
    }

    /// A reply comes without the line naming what it answers, which would take one of the few there are.
    func show(_ newest: [ChatMessage]) {
        let next = newest.map { $0.withoutReplyLine() }
        guard next != messages || drawnLetters != Self.letterSize else { return }
        messages = next
        redraw(anew: drawnLetters != Self.letterSize)
    }

    func clear() {
        messages = []
        redraw(anew: true)
    }

    /// Draws every line again, once the channel's emotes and badges are known.
    func drawAgain() {
        redraw(anew: true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitMask()
        if bounds.width != drawnWidth { redraw(anew: true) } else { place() }
    }

    private func fitMask() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeMask.frame = bounds
        edgeMask.locations = [0, NSNumber(value: Double(min(1, Self.edge / max(bounds.height, 1))))]
        CATransaction.commit()
    }

    /// Keeps the cell of every line that stays, so its emotes play on, and lays out only the ones that came.
    private func redraw(anew: Bool) {
        emptyLabel.isHidden = !messages.isEmpty
        accessibilityLabel = messages.isEmpty ? emptyLabel.text : messages.suffix(SettingsStore.shared.current.floatingChatLines).map { "\($0.author.displayName): \($0.plainText)" }.joined(separator: ". ")
        guard bounds.width > 0 else { return }
        drawnWidth = bounds.width
        drawnLetters = Self.letterSize
        let kept = anew ? [] : lines.filter { messages.contains($0.message) }
        let stays = Set(kept.map(\.message.id))
        for line in lines where !stays.contains(line.message.id) { retire(line.cell) }
        let (catalog, badges) = catalogs()
        let layout = MessageLayout(width: bounds.width, settings: settings, catalog: catalog, badges: badges, currentUserLogin: viewer())
        lines = messages.map { message in kept.first { $0.message.id == message.id } ?? draw(message, with: layout) }
        let came = lines.reversed().prefix { !stays.contains($0.message.id) }
        slide(by: kept.isEmpty ? 0 : came.reduce(0) { $0 + $1.height })
    }

    private func draw(_ message: ChatMessage, with layout: MessageLayout) -> Line {
        let laidOut = layout.layout(message)
        let cell = spare.popLast() ?? makeCell()
        cell.configure(with: laidOut, message: message, images: images, animator: animator)
        cell.isHidden = false
        return Line(message: message, cell: cell, height: laidOut.height)
    }

    private func makeCell() -> MessageCell {
        let cell = MessageCell(frame: .zero)
        cell.transform = CGAffineTransform(scaleX: 1, y: -1)
        cell.isAccessibilityElement = false
        addSubview(cell)
        return cell
    }

    private func retire(_ cell: MessageCell) {
        cell.prepareForReuse()
        cell.isHidden = true
        spare.append(cell)
    }

    private func place(liftedBy lift: CGFloat = 0) {
        var bottom = bounds.height + lift
        for line in lines.reversed() {
            line.cell.bounds = CGRect(x: 0, y: 0, width: drawnWidth, height: line.height)
            line.cell.center = CGPoint(x: drawnWidth / 2, y: bottom - line.height / 2)
            bottom -= line.height
        }
    }

    /// New lines come up from under the bottom edge and take the others along.
    private func slide(by lift: CGFloat) {
        guard lift > 0, lift < bounds.height * 2, window != nil, !isResting, !Motion.reduced else { return place() }
        UIView.performWithoutAnimation { place(liftedBy: lift) }
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.place() }
    }

    /// The viewer's own chat, without timestamps, which a few short lines have no room for.
    private var settings: Settings {
        var settings = SettingsStore.shared.current
        settings.showTimestamps = false
        settings.messageScale = 1
        settings.fontSizeDelta = Int(Self.letterSize) - 14
        return settings
    }
}
