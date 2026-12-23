import EmbrCore
import UIKit

/// The channel's page on Embr's site as a code to scan from the couch, with the address beside it for whoever types.
final class TVShareViewController: UIViewController {
    private let link: SharedLink
    private let name: String

    init(login: String, name: String) {
        link = .channel(login.lowercased())
        self.name = name
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Share This Channel", comment: "Apple TV settings row and page: a code to scan with a phone")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        let heading = Self.label(name, font: TVFont.bold(.title1), color: Theme.primaryText)
        heading.accessibilityTraits = .header
        let body = Self.label(
            String(localized: "Scan the code with a phone and send the page to anyone. The stream plays there with chat running, and nobody needs an app or an account.", comment: "Apple TV: what the page of a channel is"),
            font: TVFont.body, color: Theme.secondaryText)
        let address = Self.label(link.spoken, font: TVFont.bold(.headline), color: Theme.primaryText)
        address.adjustsFontSizeToFitWidth = true
        address.minimumScaleFactor = 0.6
        address.numberOfLines = 1
        let words = UIStackView(arrangedSubviews: [heading, body, address])
        words.axis = .vertical
        words.spacing = 28
        words.setCustomSpacing(44, after: body)

        let code = UIImageView(image: TVQRCode.image(of: link.url()))
        code.layer.magnificationFilter = .nearest
        code.contentMode = .scaleAspectFit
        code.translatesAutoresizingMaskIntoConstraints = false
        code.isAccessibilityElement = true
        code.accessibilityLabel = String(localized: "Code that opens \(link.spoken)", comment: "VoiceOver for a code to scan with a phone")
        let plate = UIView()
        plate.backgroundColor = .white
        plate.layer.cornerRadius = 36
        plate.layer.cornerCurve = .continuous
        plate.addSubview(code)

        let row = UIStackView(arrangedSubviews: [words, plate])
        row.spacing = 110
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(row)
        NSLayoutConstraint.activate([
            code.topAnchor.constraint(equalTo: plate.topAnchor, constant: 28),
            code.bottomAnchor.constraint(equalTo: plate.bottomAnchor, constant: -28),
            code.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 28),
            code.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -28),
            code.widthAnchor.constraint(equalToConstant: 480),
            code.heightAnchor.constraint(equalToConstant: 480),
            words.widthAnchor.constraint(equalToConstant: 860),
            row.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            row.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private static func label(_ text: String, font: UIFont, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        label.numberOfLines = 0
        return label
    }
}
