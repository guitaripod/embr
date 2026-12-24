import UIKit

/// A room and the pages opened from it. The bar cuts a room's small title between its buttons where the reader's letters are
/// large, so there the title is written as large as the place between them allows. The large title has a line of its own and
/// stays as it is. Once the letters are small again the plain title is set anew, since taking the written one away takes the
/// title with it.
final class RoomNavigationController: UINavigationController {
    /// What a phone's bar keeps from a title: the sidebar's button, the gear and the magnifier at one end and the bell at the
    /// other, or a sheet's Done alone.
    private static let buttonsWidth: (room: CGFloat, sheet: CGFloat) = (282, 152)

    private struct Fit: Equatable {
        let title: String
        let room: CGFloat
        let letters: UIContentSizeCategory
    }

    private var fit: Fit?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if #available(iOS 26.0, *) { fitSmallTitle() }
    }

    @available(iOS 26.0, *)
    private func fitSmallTitle() {
        guard let item = viewControllers.first?.navigationItem else { return }
        guard traitCollection.stacksRows, item.titleView == nil, let title = item.title else {
            if let fit { item.title = fit.title }
            fit = nil
            return
        }
        let buttons = item.leftBarButtonItems?.isEmpty == false ? Self.buttonsWidth.room : Self.buttonsWidth.sheet
        let wanted = Fit(title: title, room: navigationBar.bounds.width - buttons, letters: traitCollection.preferredContentSizeCategory)
        guard wanted != fit else { return }
        fit = wanted
        let traits = traitCollection.modifyingTraits { $0.preferredContentSizeCategory = min(wanted.letters, .extraExtraExtraLarge) }
        var text = AttributedString(title)
        text.uiKit.font = WholeWords.font(.preferredFont(forTextStyle: .headline, compatibleWith: traits), for: title, in: wanted.room)
        item.attributedTitle = text
    }
}
