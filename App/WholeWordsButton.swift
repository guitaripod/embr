import UIKit

/// A narrow button whose title keeps its words whole: several wrap in the middle, and where one alone is wider than the
/// button the whole title gets smaller.
@MainActor
final class WholeWordsButton: UIButton {
    private let font: () -> UIFont
    private var ownRoom = CGFloat.greatestFiniteMagnitude

    var words: String {
        didSet { if words != oldValue { setNeedsUpdateConfiguration() } }
    }

    /// The width its title has, where whoever lays the button out knows it. Without it the button goes by its own width.
    var room: CGFloat? {
        didSet { if room != oldValue { setNeedsUpdateConfiguration() } }
    }

    private static let smallest: CGFloat = 0.6

    init(_ words: String, configuration: UIButton.Configuration, room: CGFloat? = nil, font: @escaping () -> UIFont) {
        self.words = words
        self.font = font
        self.room = room
        super.init(frame: .zero)
        self.configuration = configuration
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// How wide the longest word of its title is at its full size.
    var longestWord: CGFloat { longestWord(in: font()) }

    private func longestWord(in font: UIFont) -> CGFloat {
        words.split(whereSeparator: \.isWhitespace)
            .map { (String($0) as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
            .max() ?? 0
    }

    /// Its font in the largest size at which the longest word fits, measured at that size: small letters are set wider apart.
    private var fittingFont: UIFont {
        let full = font()
        var fitting = full
        while longestWord(in: fitting) > room ?? ownRoom, fitting.pointSize > full.pointSize * Self.smallest {
            fitting = full.withSize(fitting.pointSize - 0.25)
        }
        return fitting
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let insets = configuration?.contentInsets ?? .zero
        let width = bounds.width - insets.leading - insets.trailing
        guard width > 0, width != ownRoom else { return }
        ownRoom = width
        if room == nil { setNeedsUpdateConfiguration() }
    }

    override func updateConfiguration() {
        super.updateConfiguration()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakStrategy = .standard
        var title = AttributedString(words)
        title.font = fittingFont
        title.paragraphStyle = style
        configuration?.attributedTitle = title
    }
}
