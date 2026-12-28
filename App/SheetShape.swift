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

    /// Keeps a sheet's full height just under the top edge while the page behind it hides the status bar. A floating sheet
    /// that reaches the edge is asked for the bar in the page's place: it wants the bar, the page does not, the bar comes
    /// and goes with the sheet's own height, and UIKit's layout never ends (iPadOS 27.3 and 27.4: a pull on the Hyper sheet
    /// over a full-screen stream froze the app, an empty sheet did too). Only a window with room for a floating sheet is
    /// concerned, so a phone's sheets stay as they are.
    static func keepUnderHiddenBar(_ sheet: UIViewController, over host: UIViewController) {
        guard let window = host.viewIfLoaded?.window, OrientationCoordinator.usesTabletLayout(for: window.bounds.size),
              window.windowScene?.statusBarManager?.isStatusBarHidden == true,
              let presentation = sheet.sheetPresentationController else { return }
        presentation.detents = presentation.detents.map { $0.identifier == .large ? underHiddenBar : $0 }
    }

    /// What a full-height sheet leaves free there: the height of an iPad's status bar, and as much again for a finger that
    /// pulls the sheet past its height, which lifts it by up to 26 pt. At rest 16 pt still froze an iPad mini and 24 pt did
    /// not (2026-12-28).
    static let hiddenBarGap: CGFloat = 64

    static var underHiddenBar: UISheetPresentationController.Detent {
        .custom(identifier: .large) { $0.maximumDetentValue - hiddenBarGap }
    }

    /// Prepares a sheet whose content is a single card over the page behind it, leaving the medium
    /// detent usable so the chart or the card does not cover the video it belongs to.
    static func prepareCard(_ sheet: UIViewController, from host: UIViewController) {
        prepare(sheet, from: host, keepsMediumDetent: true)
        sheet.sheetPresentationController?.largestUndimmedDetentIdentifier = .medium
    }
}
