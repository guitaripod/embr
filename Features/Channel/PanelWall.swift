import UIKit
import EmbrCore

/// A streamer's About panels as a wall of cards: pictures side by side at their own shapes, words across the page where
/// a column is too narrow for them. Every picture is already loaded, so nothing on the wall moves once it is drawn. The
/// wall comes in bands, one row of the page each, so a long one is built over several frames.
@MainActor
struct PanelWall {
    static let gap: CGFloat = 12
    let bands: [PanelArrangement.Band]
    private let panels: [StreamerProfile.Panel]
    private let pictures: [URL: UIImage]
    private let width: CGFloat
    private let columnWidth: CGFloat
    private let onOpen: (URL) -> Void

    init(_ panels: [StreamerProfile.Panel], pictures: [URL: UIImage], width: CGFloat, singleColumn: Bool, onOpen: @escaping (URL) -> Void) {
        self.panels = panels
        self.pictures = pictures
        self.width = width
        self.onOpen = onOpen
        let columns = singleColumn ? 1 : PanelArrangement.columnCount(width: width, spacing: Self.gap)
        columnWidth = PanelArrangement.columnWidth(width: width, spacing: Self.gap, columns: columns)
        let shapes = panels.map { panel in
            PanelArrangement.Panel(pictureRatio: Double(panel.imageURL.flatMap { pictures[$0] }.map(PanelCard.ratio) ?? 0), hasWords: panel.hasWords)
        }
        bands = PanelArrangement.bands(shapes, width: width, spacing: Self.gap, columns: columns)
    }

    func view(of band: PanelArrangement.Band) -> UIView {
        switch band {
        case let .spanning(index):
            return card(index, width: width)
        case let .columns(columns):
            let row = UIStackView(arrangedSubviews: columns.map { indices in
                let column = UIStackView(arrangedSubviews: indices.map { card($0, width: columnWidth) })
                column.axis = .vertical
                column.spacing = Self.gap
                return column
            })
            row.spacing = Self.gap
            row.alignment = .top
            row.distribution = .fillEqually
            return row
        }
    }

    private func card(_ index: Int, width: CGFloat) -> UIView {
        PanelCard(panels[index], picture: panels[index].imageURL.flatMap { pictures[$0] }, width: width, onOpen: onOpen)
    }
}

extension StreamerProfile.Panel {
    var hasWords: Bool { !title.isEmpty || !text.isEmpty }
}

/// One panel: its picture at its own shape, its title, its text with links that open, and the site it leads to. A tap
/// anywhere but on the text opens that site.
@MainActor
private final class PanelCard: UIControl, UITextViewDelegate {
    private static let foldedLines = 10
    static let inset: CGFloat = 14
    private let link: URL?
    private let onOpen: (URL) -> Void
    private var limitLines: ((Int) -> Void)?
    private var textHeight: NSLayoutConstraint?
    private let textWidth: CGFloat
    private var linkedText: UITextView?
    private var isFolded = false
    private let more = UIButton(configuration: .plain())

    static func ratio(_ picture: UIImage) -> CGFloat {
        guard picture.size.width > 0 else { return 0 }
        return min(picture.size.height / picture.size.width, 2)
    }

    init(_ panel: StreamerProfile.Panel, picture: UIImage?, width: CGFloat, onOpen: @escaping (URL) -> Void) {
        link = panel.linkURL
        textWidth = width - 2 * Self.inset
        self.onOpen = onOpen
        super.init(frame: .zero)
        backgroundColor = Theme.surface
        layer.cornerRadius = DetailStyle.cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true

        let stack = UIStackView()
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        var spoken: [Any] = []
        if let picture { stack.addArrangedSubview(Self.pictureView(picture)) }
        if panel.hasWords {
            stack.addArrangedSubview(words(of: panel, spoken: &spoken))
        }
        if let link {
            let destination = PanelDestination(link, title: panel.title) { [weak self] in self?.open() }
            stack.addArrangedSubview(destination)
            spoken.append(destination)
        }
        accessibilityElements = spoken
        addAction(UIAction { [weak self] _ in self?.open() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func pictureView(_ picture: UIImage) -> UIView {
        let view = UIImageView(image: picture)
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.accessibilityIgnoresInvertColors = true
        view.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
        view.setContentCompressionResistancePriority(.fittingSizeLevel, for: .vertical)
        view.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        view.setContentHuggingPriority(.fittingSizeLevel, for: .vertical)
        view.heightAnchor.constraint(equalTo: view.widthAnchor, multiplier: max(ratio(picture), 0.02)).isActive = true
        return view
    }

    private func words(of panel: StreamerProfile.Panel, spoken: inout [Any]) -> UIView {
        let words = UIStackView()
        words.axis = .vertical
        words.alignment = .fill
        words.spacing = 6
        words.isLayoutMarginsRelativeArrangement = true
        words.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: Self.inset, bottom: link == nil ? 12 : 2, trailing: Self.inset)
        if !panel.title.isEmpty {
            let title = DetailStyle.label(.headline, size: 16, weight: .semibold, lines: 0)
            title.text = panel.title
            title.accessibilityTraits = .header
            words.addArrangedSubview(title)
            spoken.append(title)
        }
        guard !panel.text.isEmpty else { return words }
        let content = PanelText.attributed(panel.text)
        let text = PanelText.hasLinks(content) ? linkedView(content) : plainView(content)
        words.addArrangedSubview(text)
        spoken.append(text)
        let full = height(of: text)
        let holds = text.heightAnchor.constraint(equalToConstant: full)
        holds.isActive = true
        textHeight = holds
        if full > PanelText.font.lineHeight * CGFloat(Self.foldedLines + 2) {
            fold(true)
            more.contentHorizontalAlignment = .leading
            more.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .touchUpInside)
            words.addArrangedSubview(more)
            spoken.append(more)
        }
        return words
    }

    /// The height of the text at the card's own width, which it knows: left to size itself, a text measured before it had
    /// that width kept room for lines it does not have.
    private func height(of text: UIView) -> CGFloat {
        ceil(text.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
    }

    /// Text without links in a label: a text view costs an iPhone several times as much to make.
    private func plainView(_ content: NSAttributedString) -> UIView {
        let label = UILabel()
        label.attributedText = content
        label.numberOfLines = 0
        label.lineBreakMode = .byTruncatingTail
        limitLines = { [weak label] in label?.numberOfLines = $0 }
        return label
    }

    private func linkedView(_ content: NSAttributedString) -> UIView {
        let text = UITextView(usingTextLayoutManager: false)
        text.isEditable = false
        text.isScrollEnabled = false
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.attributedText = content
        text.linkTextAttributes = [.foregroundColor: Theme.accent]
        text.delegate = self
        linkedText = text
        limitLines = { [weak text] lines in
            text?.textContainer.maximumNumberOfLines = lines
            text?.textContainer.lineBreakMode = lines == 0 ? .byWordWrapping : .byTruncatingTail
        }
        return text
    }

    private func fold(_ folded: Bool) {
        isFolded = folded
        limitLines?(folded ? Self.foldedLines : 0)
        if let text = textHeight?.firstItem as? UIView { textHeight?.constant = height(of: text) }
        var config = UIButton.Configuration.plain()
        config.title = folded ? String(localized: "More") : String(localized: "Less")
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)
        config.baseForegroundColor = Theme.accent
        more.configuration = config
    }

    private func toggle() {
        Haptics.selection()
        fold(!isFolded)
    }

    private func open() {
        guard let link else { return }
        Haptics.selection()
        onOpen(link)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        if hit.isDescendant(of: more) { return hit }
        if let linkedText, hit.isDescendant(of: linkedText) { return hit }
        return link == nil ? nil : self
    }

    override var isHighlighted: Bool {
        didSet {
            guard link != nil else { return }
            UIView.animate(withDuration: 0.15) { self.alpha = self.isHighlighted ? 0.6 : 1 }
        }
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content, url.scheme?.hasPrefix("http") == true else { return defaultAction }
        return UIAction { [weak self] _ in self?.onOpen(url) }
    }
}

/// The foot of a panel that opens something: the site's name and an arrow out.
@MainActor
private final class PanelDestination: UIView {
    private let onActivate: () -> Void

    init(_ link: URL, title: String, onActivate: @escaping () -> Void) {
        self.onActivate = onActivate
        super.init(frame: .zero)
        let site = PanelText.site(of: link)
        let name = DetailStyle.label(.caption1, size: 12, weight: .medium, color: Theme.secondaryText)
        name.text = site
        name.lineBreakMode = .byTruncatingMiddle
        let arrow = UIImageView(image: UIImage(systemName: "arrow.up.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2, scale: .small)))
        arrow.tintColor = Theme.secondaryText
        arrow.setContentHuggingPriority(.required, for: .horizontal)
        arrow.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [name, arrow])
        row.spacing = 6
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelCard.inset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PanelCard.inset),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .link
        accessibilityLabel = title.isEmpty ? site : "\(title), \(site)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityActivate() -> Bool {
        onActivate()
        return true
    }
}

/// A panel's Markdown as Twitch shows it: headings, bold, bullets and links, addresses written out included.
@MainActor
enum PanelText {
    static var font: UIFont { DetailStyle.font(.subheadline, size: 15, weight: .regular) }

    static func attributed(_ markdown: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var isAfterBlank = false
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                isAfterBlank = true
                continue
            }
            if result.length > 0 { result.append(NSAttributedString(string: "\n")) }
            let start = result.length
            result.append(styled(line))
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacingBefore = isAfterBlank && start > 0 ? 9 : 0
            result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: start, length: result.length - start))
            isAfterBlank = false
        }
        result.addAttribute(.foregroundColor, value: Theme.secondaryText, range: NSRange(location: 0, length: result.length))
        linkAddresses(in: result)
        return result
    }

    /// The address alone where two dashes join it to the words before it, as in "inquiries--name@site.com".
    private static func mailRange(in text: NSString, _ range: NSRange) -> NSRange {
        let dashes = text.range(of: "--", options: .backwards, range: range)
        guard dashes.location != NSNotFound else { return range }
        return NSRange(location: NSMaxRange(dashes), length: NSMaxRange(range) - NSMaxRange(dashes))
    }

    static func hasLinks(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            guard value != nil else { return }
            found = true
            stop.pointee = true
        }
        return found
    }

    /// The site a link leads to, as people say it: without the scheme and "www.".
    static func site(of link: URL) -> String {
        let host = (link.host() ?? link.absoluteString).lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func styled(_ line: String) -> NSAttributedString {
        let heading = line.prefix { $0 == "#" }.count
        let isHeading = (1...6).contains(heading) && line.dropFirst(heading).first == " "
        var body = isHeading ? line.dropFirst(heading).trimmingCharacters(in: .whitespaces) : line
        if let bullet = ["- ", "* ", "+ "].first(where: body.hasPrefix) { body = "• " + body.dropFirst(bullet.count) }
        body = body.replacing(/!\[[^\]]*\]\([^)]*\)/, with: "")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        let parsed = (try? AttributedString(markdown: body, options: options)) ?? AttributedString(body)
        let result = NSMutableAttributedString()
        for run in parsed.runs {
            let isBold = isHeading || run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
            var attributes: [NSAttributedString.Key: Any] = [.font: isBold ? DetailStyle.font(.subheadline, size: 15, weight: .semibold) : font]
            let words = String(parsed[run.range].characters)
            if let link = run.link, opens(link, under: words) { attributes[.link] = link }
            result.append(NSAttributedString(string: words, attributes: attributes))
        }
        return result
    }

    /// Whether a link from the Markdown stands as it is: web pages, and mail behind other words. The parser also links an
    /// address written out, with whatever is joined to it, which ``linkAddresses(in:)`` reads better.
    private static func opens(_ link: URL, under words: String) -> Bool {
        switch link.scheme?.lowercased() {
        case "http", "https": true
        case "mailto": !words.contains("@")
        default: false
        }
    }

    private static func linkAddresses(in text: NSMutableAttributedString) {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        for match in detector.matches(in: text.string, range: NSRange(location: 0, length: text.length)) {
            guard let url = match.url, text.attribute(.link, at: match.range.location, effectiveRange: nil) == nil else { continue }
            let range = url.scheme == "mailto" ? mailRange(in: text.string as NSString, match.range) : match.range
            let address = range == match.range ? url : URL(string: "mailto:" + (text.string as NSString).substring(with: range))
            if let address { text.addAttribute(.link, value: address, range: range) }
        }
    }
}
