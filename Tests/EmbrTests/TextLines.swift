import UIKit

extension String {
    /// How many lines these words stand on behind `lead` in a column `width` wide.
    @MainActor func lines(behind lead: String, font: UIFont, width: CGFloat) -> Int {
        let storage = NSTextStorage(string: lead + self, attributes: [.font: font])
        let manager = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)
        let own = NSRange(location: (lead as NSString).length, length: (self as NSString).length)
        var lines = 0
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(forCharacterRange: own, actualCharacterRange: nil)) { _, _, _, _, _ in lines += 1 }
        return lines
    }

    @MainActor func width(in font: UIFont) -> CGFloat {
        (self as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }
}
