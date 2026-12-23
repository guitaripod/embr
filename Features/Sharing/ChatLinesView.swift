import EmbrCore
import UIKit

/// A few chat messages, oldest on top, drawn by the real chat renderer outside a chat: the line a link carries, what a friend
/// wrote, and the messages of a shared picture.
final class ChatLinesView: UIView {
    /// How the lines are drawn, whatever the viewer's own chat looks like.
    struct Look {
        var fontSize = 15
        /// Emotes sharp enough for a picture that is looked at large.
        var emoteScale = EmoteScale.x2
        var animates = true
    }

    private(set) var messages: [ChatMessage] = []
    private var catalog = EmoteCatalog()
    private var badges = BadgeCatalog()
    private var marked: String?
    private var cells: [MessageCell] = []
    private let mark = UIView()
    private let bar = UIView()
    private let look: Look
    private let images: ImageLoading
    private let animator = EmoteAnimator()
    private var laidOutWidth: CGFloat = 0
    private var contentHeight: CGFloat = 0

    init(look: Look = Look(), images: ImageLoading = AppContainer.shared.images) {
        self.look = look
        self.images = images
        super.init(frame: .zero)
        animator.isPaused = !look.animates
        mark.layer.cornerRadius = 10
        mark.layer.cornerCurve = .continuous
        bar.layer.cornerRadius = 1.5
        for view in [mark, bar] {
            view.isHidden = true
            addSubview(view)
        }
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// - Parameter marked: the id of the message the others lead up to, set on a tinted card.
    func show(_ messages: [ChatMessage], catalog: EmoteCatalog, badges: BadgeCatalog = BadgeCatalog(), marked: String? = nil) {
        self.messages = messages
        self.catalog = catalog
        self.badges = badges
        self.marked = marked
        relayout()
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: contentHeight) }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != laidOutWidth { relayout() }
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        colorMark()
    }

    private func relayout() {
        guard bounds.width > 0 else { return }
        laidOutWidth = bounds.width
        prepareCells(messages.count)
        let layout = MessageLayout(width: bounds.width, settings: settings, catalog: catalog, badges: badges)
        let gap: CGFloat = marked == nil ? 0 : 5
        var y: CGFloat = 0
        mark.isHidden = true
        bar.isHidden = true
        for (cell, message) in zip(cells, messages) {
            let laidOut = layout.layout(message)
            if message.id == marked { y += gap }
            cell.configure(with: laidOut, message: message, images: images, animator: animator)
            cell.bounds = CGRect(x: 0, y: 0, width: laidOut.width, height: laidOut.height)
            cell.center = CGPoint(x: laidOut.width / 2, y: y + laidOut.height / 2)
            if message.id == marked {
                mark.frame = CGRect(x: ChatMetrics.cardInset, y: y - gap, width: laidOut.width - ChatMetrics.cardInset * 2, height: laidOut.height + gap * 2)
                bar.frame = CGRect(x: ChatMetrics.cardInset, y: y - gap + 7, width: 3, height: laidOut.height + gap * 2 - 14)
                mark.isHidden = false
                bar.isHidden = false
                y += gap
            }
            y += laidOut.height
        }
        colorMark()
        accessibilityLabel = messages.map { "\($0.author.displayName): \($0.plainText)" }.joined(separator: ". ")
        guard y != contentHeight else { return }
        contentHeight = y
        invalidateIntrinsicContentSize()
    }

    private func colorMark() {
        mark.backgroundColor = tintColor.withAlphaComponent(0.2)
        bar.backgroundColor = tintColor
    }

    /// The messages keep to one size and leave out the viewer's own timestamps, highlights and chat font.
    private var settings: Settings {
        var settings = SettingsStore.shared.current
        settings.showTimestamps = false
        settings.compactChat = false
        settings.messageScale = 1
        settings.fontSizeDelta = look.fontSize - 14
        settings.highlightMentions = false
        settings.highlightWords = []
        settings.highlightUsers = []
        return settings
    }

    private func prepareCells(_ count: Int) {
        while cells.count < count {
            let cell = MessageCell(frame: .zero)
            cell.transform = CGAffineTransform(scaleX: 1, y: -1)
            cell.emoteScale = look.emoteScale
            cell.isUserInteractionEnabled = false
            cell.accessibilityElementsHidden = true
            addSubview(cell)
            cells.append(cell)
        }
        for cell in cells[count...] { cell.removeFromSuperview() }
        cells.removeLast(cells.count - count)
    }
}

extension SharedLine {
    func message(at index: Int = 0) -> ChatMessage { .shared(by: name, saying: text, at: index) }
}

extension ChatMessage {
    /// A line a link carries as a chat message, so it is drawn as one. Without a name it is by "Someone".
    static func shared(by name: String?, saying text: String, at index: Int) -> ChatMessage {
        let shown = name ?? String(localized: "Someone", comment: "Stands for a chat line's writer who left no name")
        return ChatMessage(
            id: "shared-line-\(index)", channelID: "", timestamp: Date(timeIntervalSince1970: 0),
            author: ChatUser(id: "shared-line-\(shown)", login: shown.lowercased(), displayName: shown, color: sharedColor(for: shown)),
            fragments: [.text(text)])
    }

    /// The color the site draws the same name in, one of Twitch's own.
    private static func sharedColor(for name: String) -> ChatColor {
        let sum = name.lowercased().unicodeScalars.reduce(UInt32(0)) { $0 &* 31 &+ $1.value }
        return sharedColors[Int(sum) % sharedColors.count]
    }

    private static let sharedColors: [ChatColor] = [
        0xff7f50, 0x1e90ff, 0xff69b4, 0x9acd32, 0x00ff7f, 0xff4500, 0xdaa520, 0x5f9ea0, 0xb57cff, 0x2e8b57, 0xd2691e, 0xff5a5a,
    ].map { ChatColor(red: UInt8($0 >> 16 & 0xff), green: UInt8($0 >> 8 & 0xff), blue: UInt8($0 & 0xff)) }
}
