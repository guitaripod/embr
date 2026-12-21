import UIKit
import EmbrCore

/// Opens a stream out of its picture: the thumbnail the viewer tapped grows into the channel page's player and stays
/// there until the stream's first frame, and going back shrinks the page into the same thumbnail. Under Reduce Motion the
/// page is pushed plainly and only the picture carries over.
@MainActor
enum StreamOpening {
    /// How far in from the leading edge a swipe back may start, as wide as UIKit's own back swipe.
    private static let edgeWidth: CGFloat = 32

    /// - Parameters:
    ///   - picture: the stream's picture where it stands now, asked for again on the way back, when the list may have
    ///   scrolled or redrawn; nil when it is no longer on screen.
    ///   - zooms: whether the picture grows into the page. Search only hands its picture on: iOS 26 keeps the Search tab's
    ///   scope bar detached through a push, and a page growing out of a row would race it.
    static func open(_ channel: ChannelInfo, from controller: UIViewController, zooms: Bool = true, picture: @escaping @MainActor () -> UIImageView?) {
        guard let navigation = controller.navigationController else { return }
        let page = ChannelViewController(channel: channel)
        page.openingPicture = picture()?.image
        if zooms, !Motion.reduced, picture() != nil {
            page.opensFromPicture = true
            page.preferredTransition = .zoom(options: options(for: page)) { _ in picture() }
        }
        navigation.pushViewController(page, animated: true)
    }

    /// The picture of the stream shown at `indexPath`, when its row or card is on screen.
    static func picture(at indexPath: IndexPath?, in list: UICollectionView) -> UIImageView? {
        guard let indexPath, let cell = list.cellForItem(at: indexPath) else { return nil }
        return (cell as? StreamCell)?.picture ?? (cell as? StreamCardCell)?.picture
    }

    private static func options(for page: ChannelViewController) -> UIViewController.Transition.ZoomOptions {
        let options = UIViewController.Transition.ZoomOptions()
        options.alignmentRectProvider = { [weak page] _ in page?.pictureFrame }
        options.interactiveDismissShouldBegin = { [weak page] context in
            guard let page, context.willBegin else { return false }
            return page.allowsSwipeBack && startsAtLeadingEdge(context, in: page.view)
        }
        return options
    }

    /// Only a swipe in from the leading edge closes the page: a pull down belongs to the chat and to the player, which
    /// goes to picture in picture with it, and a pinch to the picture.
    private static func startsAtLeadingEdge(_ context: UIViewController.Transition.ZoomOptions.InteractionContext, in view: UIView) -> Bool {
        let rightToLeft = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let distance = rightToLeft ? view.bounds.width - context.location.x : context.location.x
        let speed = rightToLeft ? -context.velocity.dx : context.velocity.dx
        return distance <= edgeWidth && speed > abs(context.velocity.dy)
    }
}
