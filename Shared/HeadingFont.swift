import UIKit

extension UIFont {
    /// The font of a heading that may wrap, made from its text style: a label then ends the rows of Japanese and Chinese after
    /// a phrase, where the rows of any other heavy font end in the middle of a word. `most` is the largest it grows with the
    /// reader's letters.
    static func heading(
        _ style: TextStyle, size: CGFloat, weight: Weight, design: UIFontDescriptor.SystemDesign = .default, most: CGFloat? = nil
    ) -> UIFont {
        let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style)
            .addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue]])
        let font = UIFont(descriptor: descriptor.withDesign(design) ?? descriptor, size: size), metrics = UIFontMetrics(forTextStyle: style)
        return most.map { metrics.scaledFont(for: font, maximumPointSize: $0) } ?? metrics.scaledFont(for: font)
    }
}
