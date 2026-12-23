import UIKit

/// A page about the stream, shown so the stream stays in sight: a sheet under the picture on a phone held upright, and
/// a card beside or under the picture everywhere else.
@MainActor
final class PictureCard: UINavigationController {
    private static let underPicture = UISheetPresentationController.Detent.Identifier("card.underPicture")
    private weak var button: UIView?
    private weak var picture: UIView?
    private weak var page: VideoViewController?
    private let watch = PictureWatch()
    private var place: Place?

    /// `picture` is what is left in sight: the picture, or the bar that stands in for it in sound alone.
    init(_ content: UIViewController, beside button: UIView, under picture: UIView, of page: VideoViewController) {
        self.button = button
        self.picture = picture
        self.page = page
        super.init(nibName: nil, bundle: nil)
        viewControllers = [content]
        modalPresentationStyle = .popover
        guard let popover = popoverPresentationController else { return }
        popover.delegate = self
        hang(popover)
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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let picture else { return }
        watch.onChange = { [weak self] in self?.follow() }
        watch.stand(in: picture)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        watch.removeFromSuperview()
    }

    /// Hangs the card where the window has room for it as it is now. Over the picture it is dark like everything else there.
    private func hang(_ popover: UIPopoverPresentationController) {
        guard let button, let picture, let page, let window = button.window else { return }
        let place = Place.choose(
            button: button.convert(button.bounds, to: nil), picture: picture.convert(picture.bounds, to: nil),
            room: window.bounds.inset(by: window.safeAreaInsets), fold: Fold.region(in: window),
            isLeftToRight: window.effectiveUserInterfaceLayoutDirection == .leftToRight
        )
        guard place != self.place else { return }
        self.place = place
        preferredContentSize = CGSize(width: place.width, height: Place.size.height)
        overrideUserInterfaceStyle = place.isOverPicture ? .dark : .unspecified
        popover.permittedArrowDirections = place.side
        popover.passthroughViews = page.traitCollection.verticalSizeClass == .regular ? [page.view] : nil
        popover.sourceView = place.strip == nil ? button : picture
        popover.sourceRect = place.strip.map { picture.convert($0, from: nil) } ?? .null
        popover.containerView?.setNeedsLayout()
    }

    /// Takes the card along when the picture went elsewhere under it: the phone was folded or turned, or the window has
    /// another size.
    private func follow() {
        guard let popover = popoverPresentationController, presentingViewController != nil, !isBeingDismissed else { return }
        hang(popover)
        UIView.animate(withDuration: Motion.reduced ? 0 : 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            popover.containerView?.layoutIfNeeded()
        }
    }
}

/// Lies unseen in the picture and tells, once the layout is done, that the picture has another size or the phone another fold.
private final class PictureWatch: UIView {
    var onChange: () -> Void = {}
    private var isTelling = false

    func stand(in picture: UIView) {
        frame = picture.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
        picture.insertSubview(self, at: 0)
        Fold.relayout(self)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isTelling else { return }
        isTelling = true
        DispatchQueue.main.async { [weak self] in
            self?.isTelling = false
            self?.onChange()
        }
    }
}

extension PictureCard: UIPopoverPresentationControllerDelegate {
    /// A phone on its side keeps the card, since a sheet would cover the picture.
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        traitCollection.verticalSizeClass == .compact ? .none : .pageSheet
    }
}

extension PictureCard {
    /// Where a card leaves the picture alone in a window: under the button, or beside the picture over the chat, as
    /// narrow as the chat is. A picture that fills the window is covered from its far edge, where chat lies over it. On a
    /// half folded phone the card hangs beyond the fold, because UIKit keeps a card in the half it hangs in. All of it is
    /// in the window's coordinates.
    nonisolated struct Place: Equatable {
        static let size = CGSize(width: 380, height: 560)
        /// What a line and its time still read well in.
        static let narrowest: CGFloat = 300
        /// How little room beside the picture is still enough: the card then covers a strip of its edge.
        static let leastBeside: CGFloat = 240
        /// How much of the window's width a card takes where it has to stand over the picture.
        static let mostOverPicture: CGFloat = 0.45
        /// What UIKit leaves between a card and what it hangs on, and between a card and the window's edge.
        static let gap: CGFloat = 10

        var side: UIPopoverArrowDirection
        var width = size.width
        /// What the card hangs on instead of the button itself.
        var strip: CGRect?
        var isOverPicture = false

        static func choose(button: CGRect, picture: CGRect, room: CGRect, fold: FoldRegion?, isLeftToRight: Bool) -> Place {
            if room.maxY - button.maxY > size.height * 0.75 { return under(button, fold: fold) }
            guard isLeftToRight else {
                return choose(button: button.mirrored, picture: picture.mirrored, room: room.mirrored, fold: fold?.mirrored, isLeftToRight: true).mirrored
            }
            var beyond: CGFloat?
            if case .vertical(_, let maxX)? = fold, maxX > button.maxX { beyond = maxX }
            let edge = max(picture.maxX, beyond ?? picture.maxX), beside = room.maxX - edge - gap * 2
            let isOverPicture = beside + gap * 2 < leastBeside
            let wanted = max(isOverPicture ? room.width * mostOverPicture : beside, narrowest)
            let width = min(wanted, size.width, room.maxX - (beyond ?? room.minX) - gap * 2)
            let end = min(edge, room.maxX - gap * 2 - width), start = beyond ?? min(button.minX, end - 1)
            let strip = CGRect(x: start, y: button.minY, width: max(end - start, 1), height: button.height)
            return Place(side: .left, width: width, strip: strip, isOverPicture: isOverPicture)
        }

        private static func under(_ button: CGRect, fold: FoldRegion?) -> Place {
            guard case .horizontal(_, let maxY)? = fold, maxY > button.maxY else { return Place(side: .up) }
            return Place(side: .up, strip: CGRect(x: button.minX, y: maxY, width: button.width, height: 1))
        }

        private var mirrored: Place {
            Place(side: side == .left ? .right : side, width: width, strip: strip?.mirrored, isOverPicture: isOverPicture)
        }
    }
}

private nonisolated extension CGRect {
    /// The same place counted from the other side, for a window read from right to left.
    var mirrored: CGRect { CGRect(x: -maxX, y: minY, width: width, height: height) }
}

private nonisolated extension FoldRegion {
    var mirrored: FoldRegion {
        guard case .vertical(let minX, let maxX) = self else { return self }
        return .vertical(minX: -maxX, maxX: -minX)
    }
}
