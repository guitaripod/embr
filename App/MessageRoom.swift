import UIKit

extension UIView {
    /// The room a page has for a message in place of its list: between the bars, or whatever else stands above it, and
    /// the keyboard. On a small phone a message centred in the whole page lies behind the keyboard of its search field.
    func messageRoom(under top: NSLayoutYAxisAnchor? = nil) -> UILayoutGuide {
        let room = UILayoutGuide()
        addLayoutGuide(room)
        NSLayoutConstraint.activate([
            room.topAnchor.constraint(equalTo: top ?? safeAreaLayoutGuide.topAnchor),
            room.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            room.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            room.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
        ])
        return room
    }
}
