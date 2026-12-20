import UIKit
import EmbrCore

/// The newest messages of the chat being styled, drawn by the real chat renderer on the style's page: what the chat
/// will look like, with its own people and words.
final class ChatStylePreview: UIView {
    private let backdrop = ChatBackdropView()
    private var cells: [MessageCell] = []
    private let messages: [ChatMessage]
    private let catalog: EmoteCatalog
    private var style = ChatStyle.plain
    private var laidOutWidth: CGFloat = 0
    private var contentHeight: CGFloat = 0
    private let images = AppContainer.shared.images
    private let animator = EmoteAnimator()

    /// - Parameter messages: the chat's newest messages, oldest first; with fewer than three, sample lines stand in.
    init(messages: [ChatMessage], catalog: EmoteCatalog) {
        self.messages = messages.count >= 3 ? Array(messages.suffix(4)) : Self.samples()
        self.catalog = catalog
        super.init(frame: .zero)
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        clipsToBounds = true
        backdrop.frame = bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(backdrop)
        for _ in self.messages {
            let cell = MessageCell(frame: .zero)
            cell.transform = CGAffineTransform(scaleX: 1, y: -1)
            cell.isUserInteractionEnabled = false
            cell.accessibilityElementsHidden = true
            addSubview(cell)
            cells.append(cell)
        }
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.relayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ style: ChatStyle) {
        guard style != self.style || laidOutWidth == 0 else { return }
        self.style = style
        overrideUserInterfaceStyle = style.interfaceStyle
        backdrop.show(style)
        relayout()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: contentHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != laidOutWidth { relayout() }
        settleAtBottom()
    }

    /// Keeps the newest message in sight when the sheet caps the preview's height: the oldest lines slip off the top,
    /// as they do in a chat.
    private func settleAtBottom() {
        let lift = min(0, bounds.height - contentHeight)
        for cell in cells {
            cell.transform = CGAffineTransform(translationX: 0, y: lift).scaledBy(x: 1, y: -1)
        }
    }

    private func relayout() {
        let width = bounds.width
        guard width > 0 else { return }
        laidOutWidth = width
        let layout = MessageLayout(width: width, settings: SettingsStore.shared.current, catalog: catalog, badges: BadgeCatalog(), style: style)
        var y: CGFloat = 8
        for (cell, message) in zip(cells, messages) {
            let laidOut = layout.layout(message)
            cell.configure(with: laidOut, message: message, images: images, animator: animator)
            cell.bounds = CGRect(x: 0, y: 0, width: laidOut.width, height: laidOut.height)
            cell.center = CGPoint(x: laidOut.width / 2, y: y + laidOut.height / 2)
            y += laidOut.height
        }
        accessibilityLabel = String(localized: "Chat preview") + ". " + messages.map { "\($0.author.displayName): \($0.plainText)" }.joined(separator: ". ")
        let height = ceil(y + 8)
        if height != contentHeight {
            contentHeight = height
            invalidateIntrinsicContentSize()
        }
        settleAtBottom()
    }

    private static func samples() -> [ChatMessage] {
        let now = Date()
        let lines: [(ChatUser, String)] = [
            (ChatUser(id: "embr-style-1", login: "mika", displayName: "mika", color: ChatColor(red: 255, green: 105, blue: 180)), String(localized: "this stream is so cozy")),
            (ChatUser(id: "embr-style-2", login: "rexplays", displayName: "RexPlays", color: ChatColor(red: 30, green: 144, blue: 255)), String(localized: "that clutch was unreal")),
            (ChatUser(id: "embr-style-3", login: "nightowl", displayName: "nightowl", color: ChatColor(red: 255, green: 120, blue: 60)), String(localized: "gg everyone")),
        ]
        return lines.enumerated().map { index, line in
            ChatMessage(id: "embr-style-\(index)", channelID: "embr-style", timestamp: now, author: line.0, fragments: [.text(line.1)])
        }
    }
}
