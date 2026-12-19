import UIKit

extension UIViewController {
    /// Shows the navigation bar again for the page underneath as this page leaves. Inside a push or pop it waits
    /// for the transition's own animation, because unhiding at once lays out the next page's search bar while
    /// iOS 26's Search tab still holds its scope bar detached, and UIKit answers that with an uncaught
    /// NSGenericException ("Missing or detached view for search bar layout").
    func revealNavigationBarOnLeaving(animated: Bool) {
        guard let navigation = navigationController else { return }
        guard let coordinator = transitionCoordinator else {
            navigation.setNavigationBarHidden(false, animated: animated)
            return
        }
        coordinator.animate(alongsideTransition: { _ in
            navigation.setNavigationBarHidden(false, animated: animated)
        })
    }
}
