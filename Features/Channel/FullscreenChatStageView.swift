import UIKit

/// The full-screen stage: the picture and the chat are placed by arithmetic rather than by a stack,
/// since every layout is a plain division of one rectangle and the chat measures itself from the
/// frame it is given. The view spans the window; the two panes are its only children.
@MainActor
final class FullscreenChatStageView: UIView {
    let videoPane = UIView()
    let chatPane = UIView()

    var layout: FullscreenChatLayout = .glass { didSet { setNeedsLayout() } }
    var band: CGFloat = 0 { didSet { setNeedsLayout() } }
    var chatWidth: CGFloat = 0 { didSet { setNeedsLayout() } }
    var fold: FoldRegion? { didSet { setNeedsLayout() } }
    var hidesChat = false { didSet { setNeedsLayout() } }

    private static let inset: CGFloat = 12

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        videoPane.backgroundColor = .black
        videoPane.clipsToBounds = true
        chatPane.backgroundColor = .clear
        addSubview(videoPane)
        addSubview(chatPane)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.inset(by: safeAreaInsets)
        var video = bounds
        var chat = CGRect.zero
        switch layout {
        case .glass:
            video = bounds
            let width = atMost(chatWidth, area.width - 2 * Self.inset).rounded(.down)
            chat = CGRect(
                x: (area.maxX - Self.inset - width).rounded(.down),
                y: area.minY + Self.inset,
                width: width,
                height: max(0, area.height - 2 * Self.inset)
            )
        case .page:
            if bounds.width > bounds.height {
                let width = atMost(chatWidth, area.width - 280)
                chat = CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
                if case .vertical(_, let maxX)? = fold, area.maxX - maxX >= 240 {
                    chat = CGRect(x: maxX, y: area.minY, width: area.maxX - maxX, height: area.height)
                }
                video = CGRect(x: area.minX, y: area.minY, width: max(0, chat.minX - area.minX), height: area.height)
            } else {
                let height = min(area.height, area.width * 9 / 16).rounded(.down)
                video = CGRect(x: area.minX, y: area.minY, width: area.width, height: height)
                chat = CGRect(x: area.minX, y: video.maxY, width: area.width, height: max(0, area.maxY - video.maxY))
            }
        case .band:
            let height = atMost(band, area.height - 120)
            var picture = max(0, (area.maxY - height).rounded(.down))
            var chatTop = picture
            if case .horizontal(_, let maxY)? = fold, bounds.maxY - maxY >= 150 {
                chatTop = maxY
                picture = maxY
            }
            video = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: picture)
            chat = CGRect(x: bounds.minX, y: chatTop, width: bounds.width, height: max(0, bounds.maxY - chatTop))
        case .focus:
            chat = bounds
            let width = atMost(min(430, bounds.width * 0.42), area.width - 2 * Self.inset).rounded(.down)
            video = CGRect(
                x: area.minX + Self.inset,
                y: area.minY + Self.inset,
                width: width,
                height: (width * 9 / 16).rounded(.down)
            )
        case .ticker:
            video = bounds
        }
        if hidesChat {
            chat = .zero
            video = bounds
        }
        videoPane.frame = video.integral
        chatPane.frame = chat.integral
        videoPane.isHidden = video.isEmpty
        chatPane.isHidden = chat.isEmpty
    }

    private func atMost(_ value: CGFloat, _ limit: CGFloat) -> CGFloat {
        max(0, min(value, limit))
    }
}
