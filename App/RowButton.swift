import UIKit

extension UIButton {
    /// A button that shares a narrow row with others: slim at its sides, its words smaller rather than broken, and without its
    /// symbol where large letters leave no room for both.
    static func sharingRow(_ wanted: Configuration) -> UIButton {
        var configuration = wanted
        configuration.contentInsets.leading = 10
        configuration.contentInsets.trailing = 10
        configuration.titleLineBreakMode = .byTruncatingTail
        let symbol = configuration.image
        let button = UIButton(configuration: configuration)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.configurationUpdateHandler = { button in
            button.configuration?.image = button.traitCollection.stacksRows ? nil : symbol
        }
        return button
    }
}
