import EmbrCore
import UIKit

/// A piece of chat as a picture: whose chat it is and what they were doing, the messages with their real emotes and badges, and
/// the address that leads there, over the glow of a fire. Drawn and rendered on the device, always dark, always as wide.
final class ChatPictureCard: UIView {
    /// The card's width in points; the picture is three pixels to each.
    static let width: CGFloat = 360

    /// What the names have to read on.
    static let page = ChatStyle.Ink(0x0E0B14)

    let lines = ChatLinesView(look: ChatLinesView.Look(fontSize: 17, emoteScale: .x4, animates: true))
    private let avatar = UIImageView()
    private let nameLabel = UILabel()
    private let detailLabel = UILabel()
    private let liveBadge = UILabel()
    private let addressLabel = UILabel()
    private let glow = CAGradientLayer()
    private let ember = CAGradientLayer()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width, height: 10))
        overrideUserInterfaceStyle = .dark
        tintColor = UIColor(red: 1, green: 0.55, blue: 0.2, alpha: 1)
        backgroundColor = Self.page.uiColor
        clipsToBounds = true
        setUpGlow()
        setUpContent()
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(channel: String, avatar image: UIImage?, detail: String?, isLive: Bool, address: String) {
        nameLabel.text = channel
        avatar.image = image ?? avatar.image
        detailLabel.text = detail
        detailLabel.isHidden = detail?.isEmpty ?? true
        liveBadge.isHidden = !isLive
        addressLabel.text = address
    }

    /// The card as it stands, three pixels to the point.
    func picture() -> UIImage {
        layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in
            drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let height = min(bounds.height, 230)
        glow.frame = CGRect(x: -bounds.width * 0.25, y: bounds.height - height * 0.62, width: bounds.width * 1.5, height: height * 1.24)
        ember.frame = CGRect(x: bounds.width * 0.35, y: bounds.height - height * 0.36, width: bounds.width * 0.9, height: height * 0.72)
        CATransaction.commit()
    }

    /// Two fires below the bottom edge: a wide violet one and a small orange one in front of it.
    private func setUpGlow() {
        let colors: [(CAGradientLayer, UIColor, CGFloat)] = [
            (glow, UIColor(red: 0.56, green: 0.27, blue: 0.98, alpha: 1), 0.42),
            (ember, UIColor(red: 1, green: 0.42, blue: 0.12, alpha: 1), 0.5),
        ]
        for (layer, color, strength) in colors {
            layer.type = .radial
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 1)
            layer.colors = [strength, strength * 0.55, strength * 0.2, 0].map { color.withAlphaComponent($0).cgColor }
            layer.locations = [0, 0.35, 0.68, 1]
            self.layer.addSublayer(layer)
        }
    }

    private func setUpContent() {
        avatar.contentMode = .scaleAspectFill
        avatar.backgroundColor = UIColor.white.withAlphaComponent(0.1)
        avatar.layer.cornerRadius = 21
        avatar.clipsToBounds = true

        nameLabel.font = .systemFont(ofSize: 18, weight: .bold)
        nameLabel.textColor = .white
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        detailLabel.textColor = UIColor.white.withAlphaComponent(0.68)
        detailLabel.lineBreakMode = .byTruncatingTail
        liveBadge.text = " \(String(localized: "LIVE")) "
        liveBadge.font = .systemFont(ofSize: 11.5, weight: .heavy)
        liveBadge.textColor = .white
        liveBadge.backgroundColor = UIColor(red: 0.92, green: 0.1, blue: 0.2, alpha: 1)
        liveBadge.layer.cornerRadius = 4
        liveBadge.clipsToBounds = true
        liveBadge.setContentHuggingPriority(.required, for: .horizontal)
        liveBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let nameRow = UIStackView(arrangedSubviews: [nameLabel, liveBadge])
        nameRow.spacing = 8
        nameRow.alignment = .center
        let words = UIStackView(arrangedSubviews: [nameRow, detailLabel])
        words.axis = .vertical
        words.alignment = .leading
        words.spacing = 2
        let head = UIStackView(arrangedSubviews: [avatar, words])
        head.spacing = 12
        head.alignment = .center

        let mark = UIImageView(image: UIImage(systemName: "flame.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)))
        mark.tintColor = UIColor(red: 1, green: 0.62, blue: 0.3, alpha: 1)
        mark.setContentHuggingPriority(.required, for: .horizontal)
        addressLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        addressLabel.textColor = UIColor.white.withAlphaComponent(0.86)
        addressLabel.adjustsFontSizeToFitWidth = true
        addressLabel.minimumScaleFactor = 0.7
        let foot = UIStackView(arrangedSubviews: [mark, addressLabel])
        foot.spacing = 7
        foot.alignment = .center

        for view in [head, lines, foot] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let inset: CGFloat = 20
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 42),
            avatar.heightAnchor.constraint(equalToConstant: 42),
            liveBadge.heightAnchor.constraint(equalToConstant: 18),
            head.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            head.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -inset),
            lines.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 14),
            lines.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset - ChatMetrics.edge),
            lines.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(inset - ChatMetrics.edge)),
            foot.topAnchor.constraint(equalTo: lines.bottomAnchor, constant: 18),
            foot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            foot.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -inset),
            foot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
        ])
    }
}
