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
/// Where the row writes the value under its title, only the arrows of its menu are left here.
@MainActor
final class SettingsValueButton: UIButton {
    /// The clear edge before the value, and before the arrows alone, which a finger has to find.
    private static let edge: (words: CGFloat, arrows: CGFloat) = (8, 28)

    var words = "" {
        didSet { if words != oldValue { redraw() } }
    }

    var showsWords = true {
        didSet { if showsWords != oldValue { redraw() } }
    }

    /// What its longest word needs beside the arrows.
    var longestWord: CGFloat {
        guard let configuration else { return 0 }
        let arrows = configuration.image.map { $0.size.width + configuration.imagePadding } ?? 0
        return WholeWords.longest(in: words, font: .preferredFont(forTextStyle: .body)) + arrows + Self.edge.words + configuration.contentInsets.trailing
    }

    /// What the arrows take of the row where they stand alone.
    var arrowsWidth: CGFloat {
        guard let configuration else { return 0 }
        return Self.edge.arrows + (configuration.image?.size.width ?? 0) + configuration.contentInsets.trailing
    }

    /// What its share of the row leaves for its words.
    func wordsRoom(in share: CGFloat) -> CGFloat { share - longestWord + WholeWords.longest(in: words, font: .preferredFont(forTextStyle: .body)) }

    private func redraw() {
        configuration?.title = showsWords ? words : nil
        configuration?.contentInsets.leading = showsWords ? Self.edge.words : Self.edge.arrows
        invalidateIntrinsicContentSize()
    }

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
/// needs, since a list asks only the title for the height. Where even a word of the value would have to be broken, as large
/// letters make it, the value stands under the title, and in such letters also where it would take three lines beside it or
/// where that takes the row no more height.
@MainActor
final class SettingsRowCell: UICollectionViewListCell {
    /// The value this row shares its width with, or nil for a row without one.
    private weak var value: SettingsValueButton?
    /// The title and what it means as the page wrote them, without a value under them.
    private var written: UIListContentConfiguration?

    /// What the list keeps clear at both ends of a row together.
    private static let margins: CGFloat = 40

    func show(_ content: UIListContentConfiguration, value button: SettingsValueButton) {
        written = content
        value = button
        contentConfiguration = content
        accessories = [.customView(configuration: .init(customView: button, placement: .trailing(), reservedLayoutWidth: .actual))]
    }

    func forgetValue() {
        written = nil
        value = nil
    }

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        shareRow(of: attributes.size.width)
        let fitted = super.preferredLayoutAttributesFitting(attributes)
        if let value { fitted.size.height = max(fitted.size.height, value.intrinsicContentSize.height) }
        return fitted
    }

    private func shareRow(of width: CGFloat) {
        guard let value, let written else { return }
        let title = written.text ?? "", subtitle = written.secondaryText ?? ""
        let icon = written.image == nil ? 0 : written.imageProperties.reservedLayoutSize.width + written.imageToTextPadding
        let room = width - Self.margins - icon
        let share = SettingsValueShare.widest(
            room: room,
            title: (title as NSString).size(withAttributes: [.font: written.textProperties.font]).width.rounded(.up),
            word: max(WholeWords.longest(in: title, font: written.textProperties.font), WholeWords.longest(in: subtitle, font: written.secondaryTextProperties.font)))
        let fits = value.longestWord <= share && !(traitCollection.stacksRows && Self.readsBetterStacked(written, value: value, room: room, share: share))
        value.widest = fits ? share : .greatestFiniteMagnitude
        value.showsWords = fits
        let shown = fits ? written : Self.stacking(value.words, in: written)
        if shown != contentConfiguration as? UIListContentConfiguration { contentConfiguration = shown }
    }

    /// Whether a value that needs three lines in its share, or more than one in a row that is no higher with the title and the
    /// value on lines of their own, is better set under the title.
    private static func readsBetterStacked(_ written: UIListContentConfiguration, value: SettingsValueButton, room: CGFloat, share: CGFloat) -> Bool {
        let letters = UIFont.preferredFont(forTextStyle: .body)
        let beside = height(of: value.words, font: letters, in: value.wordsRoom(in: share)), line = height(of: value.words, font: letters, in: .greatestFiniteMagnitude)
        guard beside > line else { return false }
        guard beside < line * 2.5 else { return true }
        func words(in width: CGFloat) -> CGFloat {
            height(of: written.text, font: written.textProperties.font, in: width) + height(of: written.secondaryText, font: written.secondaryTextProperties.font, in: width)
        }
        let under = room - value.arrowsWidth
        return words(in: under) + height(of: value.words, font: letters, in: under) <= max(words(in: room - share - SettingsValueShare.gap), beside) + 1
    }

    private static func height(of text: String?, font: UIFont, in width: CGFloat) -> CGFloat {
        guard let text, !text.isEmpty else { return 0 }
        let room = CGSize(width: width, height: .greatestFiniteMagnitude)
        return (text as NSString).boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).height
    }

    /// The row's words with its value under the title, over what the title means.
    private static func stacking(_ value: String, in written: UIListContentConfiguration) -> UIListContentConfiguration {
        var content = written
        let text = NSMutableAttributedString(string: value, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
        if let subtitle = written.secondaryText {
            text.append(NSAttributedString(string: "\n" + subtitle, attributes: [.font: written.secondaryTextProperties.font]))
        }
        content.secondaryAttributedText = text
        return content
    }
}
