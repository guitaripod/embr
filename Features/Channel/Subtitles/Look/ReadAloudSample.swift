import EmbrCore
import UIKit

/// A chat message with the mark it gets when the streamer reads it aloud, drawn by the chat's own renderer.
final class ReadAloudSample: UIView {
    private let cell = MessageCell(frame: .zero)
    private let animator = EmoteAnimator()
    private var mark = SubtitleLook.Mark.tick
    private var height: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.surface
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        cell.transform = CGAffineTransform(scaleX: 1, y: -1)
        addSubview(cell)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self, SupporterThemeTrait.self]) { (self: Self, _: UITraitCollection) in
            self.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ mark: SubtitleLook.Mark) {
        guard mark != self.mark else { return }
        self.mark = mark
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let layout = MessageLayout(width: bounds.width - 8, settings: SettingsStore.shared.current, catalog: EmoteCatalog(), badges: BadgeCatalog())
        let message = Self.message(marked: mark), laidOut = layout.layout(message)
        cell.configure(with: laidOut, message: message, images: AppContainer.shared.images, animator: animator)
        cell.bounds = CGRect(x: 0, y: 0, width: laidOut.width, height: laidOut.height)
        cell.center = CGPoint(x: bounds.midX, y: 6 + laidOut.height / 2)
        guard height != laidOut.height + 12 else { return }
        height = laidOut.height + 12
        invalidateIntrinsicContentSize()
    }

    private static func message(marked mark: SubtitleLook.Mark) -> ChatMessage {
        let author = ChatUser(id: "embr-look-1", login: "mika", displayName: "mika", color: ChatColor(red: 255, green: 105, blue: 180))
        var message = ChatMessage(id: "embr-look", channelID: "embr-look", timestamp: Date(), author: author, fragments: [.text(String(localized: "this stream is so cozy"))])
        message.readAloud = ReadAloud(from: 0, to: 0, mark: mark)
        return message
    }
}
