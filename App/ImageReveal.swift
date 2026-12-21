import UIKit

extension UIImageView {
    private static let revealDuration: TimeInterval = 0.22

    /// Shows a picture that had to be waited for by fading it in over what stood there, so a list fills in softly instead
    /// of popping. A picture already at hand is set directly and never fades.
    func reveal(_ image: UIImage?) {
        guard let image, window != nil else {
            self.image = image
            return
        }
        UIView.transition(with: self, duration: Self.revealDuration, options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]) {
            self.image = image
        }
    }
}
