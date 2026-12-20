import UIKit

/// How a folded composer comes and goes, which a viewer does hundreds of times a day: it is there the moment the
/// finger lifts, rising a few points as the keyboard carries it up, and gone as soon as writing ends, sinking as it
/// fades, so nothing ever waits on it. The layout the chat hands over moves on a critically damped spring, the
/// keyboard's own animation carrying the composer the rest of the way.
@MainActor
enum ComposerReveal {
    private static let rise: CGFloat = 14
    private static let sink: CGFloat = 10

    static func run(_ composer: UIView, opens: Bool, layout: @escaping () -> Void, completion: @escaping () -> Void) {
        if opens, composer.alpha < 0.01 {
            composer.transform = CGAffineTransform(translationX: 0, y: rise).scaledBy(x: 0.98, y: 0.98)
        }
        UIView.animate(
            withDuration: opens ? 0.12 : 0.1, delay: 0,
            options: [opens ? .curveEaseOut : .curveEaseIn, .beginFromCurrentState, .allowUserInteraction]
        ) {
            composer.alpha = opens ? 1 : 0
        }
        UIView.animate(
            springDuration: opens ? 0.34 : 0.3, bounce: 0, initialSpringVelocity: 0, delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            composer.transform = opens ? .identity : CGAffineTransform(translationX: 0, y: sink)
            layout()
        } completion: { _ in
            if !opens, composer.alpha < 0.01 { composer.transform = .identity }
            completion()
        }
    }
}
