import UIKit

/// How much of a row its value may take beside the title.
nonisolated enum SettingsValueShare {
    /// Room kept between the two.
    static let gap: CGFloat = 12
    /// What a value always gets, however long the title's words are.
    static let least: CGFloat = 72

    /// The title and the value each keep to one line while both fit in `room`. When they do not, the value wraps within half of
    /// it or in what a short title leaves, and gives up more where the longest `word` beside it would have to be broken.
    static func widest(room: CGFloat, title: CGFloat, word: CGFloat) -> CGFloat {
        max(least, min(max(room / 2, room - title - gap), room - word - gap))
    }
}

/// A row's value with its menu. It keeps to one line while its share of the row allows, and wraps against its end beyond that.
@MainActor
final class SettingsValueButton: UIButton {
    /// Its share of the row, which the row sets.
    var widest = CGFloat.greatestFiniteMagnitude {
        didSet { if widest != oldValue { invalidateIntrinsicContentSize() } }
    }

    override var intrinsicContentSize: CGSize { sharing(super.intrinsicContentSize) }

    override func sizeThatFits(_ size: CGSize) -> CGSize { sharing(super.sizeThatFits(size)) }

    private func sharing(_ size: CGSize) -> CGSize {
        size.width > widest ? super.sizeThatFits(CGSize(width: widest, height: .greatestFiniteMagnitude)) : size
    }
}

/// A row of a settings page. Beside a value with a menu it keeps the words of its title whole: a value in a long language used
/// to take the width it wanted and leave the title a few letters a line. A value of several lines makes the row as tall as it
/// needs, since a list asks only the title for the height.
@MainActor
final class SettingsRowCell: UICollectionViewListCell {
    /// The value this row shares its width with, or nil for a row without one.
    weak var value: SettingsValueButton?

    /// What the list keeps clear at both ends of a row together.
    private static let margins: CGFloat = 40

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        shareRow(of: attributes.size.width)
        let fitted = super.preferredLayoutAttributesFitting(attributes)
        if let value { fitted.size.height = max(fitted.size.height, value.intrinsicContentSize.height) }
        return fitted
    }

    private func shareRow(of width: CGFloat) {
        guard let value, let content = contentConfiguration as? UIListContentConfiguration else { return }
        let title = content.text ?? "", subtitle = content.secondaryText ?? ""
        let icon = content.image == nil ? 0 : content.imageProperties.reservedLayoutSize.width + content.imageToTextPadding
        value.widest = SettingsValueShare.widest(
            room: width - Self.margins - icon,
            title: Self.width(of: title, in: content.textProperties.font),
            word: max(Self.longestWord(of: title, in: content.textProperties.font), Self.longestWord(of: subtitle, in: content.secondaryTextProperties.font)))
    }

    private static func longestWord(of text: String, in font: UIFont) -> CGFloat {
        text.split(whereSeparator: \.isWhitespace).map { width(of: String($0), in: font) }.max() ?? 0
    }

    private static func width(of text: String, in font: UIFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }
}
