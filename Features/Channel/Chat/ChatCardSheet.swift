import UIKit

/// How the cards chat opens (a chatter, an emote) present themselves: a sheet that stays a card even where the window
/// is short, as on a phone turned sideways in full screen, so the stream still shows around it, a tap beside it or a
/// pull down puts it away, and a close button is always there.
@MainActor
enum ChatCardSheet {
    static func configure(_ controller: UIViewController, detents: [UISheetPresentationController.Detent]) {
        controller.modalPresentationStyle = .pageSheet
        guard let sheet = controller.sheetPresentationController else { return }
        sheet.detents = detents
        sheet.prefersGrabberVisible = true
        sheet.prefersEdgeAttachedInCompactHeight = true
        sheet.preferredCornerRadius = 28
    }

    /// The round close button every card carries in its top trailing corner.
    static func closeButton(dismissing controller: UIViewController) -> UIButton {
        let button = UIButton(type: .close, primaryAction: UIAction { [weak controller] _ in
            Haptics.selection()
            controller?.dismiss(animated: true)
        })
        button.accessibilityLabel = String(localized: "Close")
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    /// Pins a close button to the card's top trailing corner, over everything else on it.
    @discardableResult
    static func installCloseButton(in controller: UIViewController) -> UIButton {
        let button = closeButton(dismissing: controller)
        controller.view.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.topAnchor, constant: 14),
            button.trailingAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            button.widthAnchor.constraint(equalToConstant: 30),
            button.heightAnchor.constraint(equalToConstant: 30),
        ])
        return button
    }
}
