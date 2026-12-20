#if os(iOS)
import UIKit

/// The lifted copy of a message shown above its context menu. The chat's list runs upside down so new messages sit at
/// the bottom, which leaves UIKit's own snapshot of the row squashed, so the row is drawn upright on a Liquid Glass
/// card. The card sits in the chat exactly over the row for as long as the menu is open, so the lift starts on the row
/// and the way back ends on it; the glass gathers as the finger presses and melts away as the menu closes.
@MainActor
final class MessageMenuLift {
    private static let padding: CGFloat = 12
    private static let maximumHeight: CGFloat = 320
    private static let cornerRadius: CGFloat = 22

    let identifier: String
    private let card = UIView()
    private let glass = Glass.view(cornerRadius: MessageMenuLift.cornerRadius)
    private let target: UIPreviewTarget
    private weak var cell: MessageCell?

    init?(cell: MessageCell, identifier: String, in host: UIView) {
        let bounds = cell.bounds
        guard bounds.width > 1, bounds.height > 1, let image = Self.uprightImage(of: cell) else { return nil }
        self.identifier = identifier
        self.cell = cell
        let size = CGSize(width: bounds.width, height: bounds.height + Self.padding * 2)
        card.isUserInteractionEnabled = false
        card.bounds = CGRect(origin: .zero, size: size)
        card.center = host.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: cell)
        glass.translatesAutoresizingMaskIntoConstraints = true
        glass.frame = card.bounds
        glass.alpha = 0
        card.addSubview(glass)
        let text = UIImageView(image: image)
        text.frame = CGRect(x: 0, y: Self.padding, width: bounds.width, height: bounds.height)
        card.addSubview(text)
        host.addSubview(card)
        let scale = min(1, Self.maximumHeight / size.height)
        target = UIPreviewTarget(container: host, center: card.center, transform: CGAffineTransform(scaleX: scale, y: scale))
        cell.contentView.alpha = 0
        rise()
    }

    /// The card as UIKit lifts it and lays it back.
    func preview() -> UITargetedPreview {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: card.bounds, cornerRadius: Self.cornerRadius)
        return UITargetedPreview(view: card, parameters: parameters, target: target)
    }

    /// The glass gathers under the message as the finger presses.
    private func rise() {
        guard !Motion.reduced else {
            glass.alpha = 1
            return
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.glass.alpha = 1
        }
    }

    /// The glass melts away as the card settles back on the row, which then takes its place again.
    func end(with animator: UIContextMenuInteractionAnimating?, removed: @escaping () -> Void) {
        guard let animator, !Motion.reduced else {
            remove()
            return removed()
        }
        animator.addAnimations { self.glass.alpha = 0 }
        animator.addCompletion { [weak self] in
            self?.remove()
            removed()
        }
    }

    /// Takes the card away at once, as when the chat moves under an unfinished press.
    func remove() {
        card.removeFromSuperview()
        cell?.contentView.alpha = 1
    }

    private static func uprightImage(of cell: MessageCell) -> UIImage? {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        format.scale = max(2, cell.traitCollection.displayScale)
        let transform = cell.contentView.transform
        cell.contentView.transform = .identity
        defer { cell.contentView.transform = transform }
        return UIGraphicsImageRenderer(bounds: cell.bounds, format: format).image { context in
            cell.contentView.layer.render(in: context.cgContext)
        }
    }
}
#endif
