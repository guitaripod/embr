import UIKit

/// A page about the stream, shown so the stream stays in sight: a sheet under the picture on a phone held upright, and
/// a card at the subtitle button everywhere else.
@MainActor
final class PictureCard: UINavigationController {
    private static let size = CGSize(width: 380, height: 560)
    private static let underPicture = UISheetPresentationController.Detent.Identifier("card.underPicture")

    /// `picture` is what a sheet leaves in sight: the picture, or the bar that stands in for it in sound alone.
    init(_ content: UIViewController, beside button: UIView, under picture: UIView, of page: VideoViewController) {
        super.init(nibName: nil, bundle: nil)
        viewControllers = [content]
        modalPresentationStyle = .popover
        preferredContentSize = Self.size
        guard let popover = popoverPresentationController else { return }
        let side = Self.side(of: button)
        if side == .any { overrideUserInterfaceStyle = .dark }
        popover.sourceItem = button
        popover.permittedArrowDirections = side
        popover.delegate = self
        if page.traitCollection.verticalSizeClass == .regular { popover.passthroughViews = [page.view] }
        let sheet = popover.adaptiveSheetPresentationController
        sheet.detents = [.custom(identifier: Self.underPicture) { [weak picture] context in
            guard let picture, let window = picture.window else { return context.maximumDetentValue * 0.6 }
            let left = window.bounds.height - picture.convert(picture.bounds, to: nil).maxY - window.safeAreaInsets.bottom
            return min(max(left, context.maximumDetentValue * 0.45), context.maximumDetentValue)
        }, .large()]
        sheet.largestUndimmedDetentIdentifier = Self.underPicture
        sheet.prefersGrabberVisible = true
        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Where the card leaves the picture alone when the window has room there: under the button, or beside it over the
    /// chat. Over the picture it is dark like everything else there.
    private static func side(of button: UIView) -> UIPopoverArrowDirection {
        guard let window = button.window else { return .any }
        let place = button.convert(button.bounds, to: nil), room = window.bounds.inset(by: window.safeAreaInsets)
        if room.maxY - place.maxY > size.height * 0.75 { return .up }
        let isLeftToRight = window.effectiveUserInterfaceLayoutDirection == .leftToRight
        let beside = isLeftToRight ? room.maxX - place.maxX : place.minX - room.minX
        guard beside > size.width * 0.9 else { return .any }
        return isLeftToRight ? .left : .right
    }
}

extension PictureCard: UIPopoverPresentationControllerDelegate {
    /// A phone on its side keeps the card, since a sheet would cover the picture.
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        traitCollection.verticalSizeClass == .compact ? .none : .pageSheet
    }
}
