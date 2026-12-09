import UIKit

/// Gives a sheet a shape that survives the window it was presented on: a vertical bar's column and
/// a fold both make a medium detent land in the wrong place, and a sheet presented there can finish
/// below the display's last row. Where that can happen the sheet takes the window's height and a
/// grabber, so dragging it down is the way out in every pose.
@MainActor
enum SheetShape {
    /// Prepares a sheet about to be presented from `host`.
    static func prepare(_ sheet: UIViewController, from host: UIViewController, keepsMediumDetent: Bool = false) {
        guard let presentation = sheet.sheetPresentationController else { return }
        let vertical = VerticalBar.isPresent(in: host.traitCollection)
        let folded = host.isViewLoaded && Fold.region(in: host.view) != nil
        let sideways = OrientationCoordinator.isSideways(host.view.bounds.size)
        presentation.prefersGrabberVisible = true
        if vertical || folded || (sideways && !keepsMediumDetent) {
            presentation.detents = [.large()]
            presentation.largestUndimmedDetentIdentifier = nil
        } else if !keepsMediumDetent {
            presentation.detents = [.medium(), .large()]
        }
        presentation.prefersEdgeAttachedInCompactHeight = true
    }

    /// Prepares a sheet whose content is a single card over the page behind it, leaving the medium
    /// detent usable so the chart or the card does not cover the video it belongs to.
    static func prepareCard(_ sheet: UIViewController, from host: UIViewController) {
        prepare(sheet, from: host, keepsMediumDetent: true)
        sheet.sheetPresentationController?.largestUndimmedDetentIdentifier = .medium
    }
}
