import UIKit
import EmbrCore

/// The lifted copy of a message shown above its context menu. The chat's collection view is
/// flipped upside down so new messages sit at the bottom, which leaves UIKit's own snapshot of
/// the row steeply squashed; this renders the row upright on its own and hands back a card.
@MainActor
enum MessageMenuPreview {
    private static let padding: CGFloat = 12
    private static let maximumHeight: CGFloat = 320
    private static let cornerRadius: CGFloat = 16

    static func make(for cell: MessageCell, in host: UIView) -> UITargetedPreview? {
        let bounds = cell.bounds
        guard bounds.width > 1, bounds.height > 1, let image = uprightImage(of: cell) else { return nil }
        let cardSize = CGSize(width: bounds.width, height: bounds.height + padding * 2)
        let scale = min(1, maximumHeight / cardSize.height)
        let card = UIView(frame: CGRect(origin: .zero, size: cardSize))
        card.backgroundColor = Theme.surfaceElevated
        card.layer.cornerRadius = cornerRadius
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true

        let snapshot = UIImageView(image: image)
        snapshot.frame = CGRect(x: 0, y: padding, width: bounds.width, height: bounds.height)
        snapshot.contentMode = .scaleAspectFit
        card.addSubview(snapshot)

        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: card.bounds, cornerRadius: cornerRadius)
        let center = host.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: cell)
        let transform = scale < 1 ? CGAffineTransform(scaleX: scale, y: scale) : .identity
        let target = UIPreviewTarget(container: host, center: center, transform: transform)
        return UITargetedPreview(view: card, parameters: parameters, target: target)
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
