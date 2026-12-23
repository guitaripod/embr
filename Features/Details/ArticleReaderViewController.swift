import UIKit
import EmbrCore
import MidgarCore

/// The encyclopedia block of a detail page: the article's opening, its chapters, and a way into the whole of it.
@MainActor
enum ArticleTeaser {
    static func section(_ article: GrokipediaArticle, from host: UIViewController) -> UIView {
        var content: [UIView] = []
        let lead = article.leadParagraphs.prefix(2).joined(separator: "\n\n")
        if !lead.isEmpty { content.append(ExpandableText(lead, lines: 6)) }
        let chapters = article.chapters.prefix(6)
        if !chapters.isEmpty {
            content.append(LinkList(chapters.map { chapter in
                LinkList.Row(title: chapter.title, subtitle: nil, symbol: "text.alignleft") { [weak host] in
                    guard let host else { return }
                    open(article, chapter: chapter.title, from: host)
                }
            }))
        }
        let minutes = max(1, article.wordCount / 230)
        var config = UIButton.Configuration.tinted()
        config.title = String(localized: "Read Full Article")
        config.subtitle = String(localized: "\(minutes) min read on Grokipedia")
        config.image = UIImage(systemName: "book.pages")
        config.imagePadding = 10
        config.cornerStyle = .large
        config.baseForegroundColor = Theme.accent
        config.baseBackgroundColor = Theme.accent
        config.buttonSize = .large
        let read = UIButton(configuration: config)
        read.addAction(UIAction { [weak host] _ in
            guard let host else { return }
            Haptics.selection()
            open(article, chapter: nil, from: host)
        }, for: .touchUpInside)
        content.append(read)
        return DetailSection(title: String(localized: "Encyclopedia"), content: content)
    }

    static func open(_ article: GrokipediaArticle, chapter: String?, from host: UIViewController) {
        let reader = ArticleReaderViewController(article: article, chapter: chapter)
        if let navigation = host.navigationController {
            navigation.setNavigationBarHidden(false, animated: true)
            navigation.pushViewController(reader, animated: true)
        } else {
            host.present(UINavigationController(rootViewController: reader), animated: true)
        }
    }
}

/// A Grokipedia article set for reading: its title, the opening, every section with its headings, a menu of chapters
/// to jump to, and the article on the web.
@MainActor
final class ArticleReaderViewController: UIViewController {
    private let article: GrokipediaArticle
    private let startChapter: String?
    private let textView = UITextView()
    private var chapterRanges: [(title: String, range: NSRange)] = []
    private var jumped = false

    init(article: GrokipediaArticle, chapter: String?) {
        self.article = article
        startChapter = chapter
        super.init(nibName: nil, bundle: nil)
        title = article.title
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        textView.isEditable = false
        textView.backgroundColor = .clear
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 20, left: 0, bottom: 40, right: 0)
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.attributedText = makeText()
        view.addSubview(textView)
        let width = textView.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -2 * DetailStyle.gutter)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            textView.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            width,
        ])
        var items: [UIBarButtonItem] = []
        if let url = article.pageURL {
            items.append(UIBarButtonItem(image: UIImage(systemName: "safari"), primaryAction: UIAction { [weak self] _ in self?.openWebLink(url) }))
        }
        if chapterRanges.count > 1 {
            let actions = chapterRanges.map { chapter in
                UIAction(title: chapter.title) { [weak self] _ in self?.jump(to: chapter.range) }
            }
            items.append(UIBarButtonItem(image: UIImage(systemName: "list.bullet"), menu: UIMenu(title: String(localized: "Chapters"), children: actions)))
        }
        navigationItem.rightBarButtonItems = items
        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("article")
        guard !jumped else { return }
        jumped = true
        if let startChapter, let range = chapterRanges.first(where: { $0.title == startChapter })?.range { jump(to: range) }
    }

    private func jump(to range: NSRange) {
        textView.layoutIfNeeded()
        let start = textView.position(from: textView.beginningOfDocument, offset: range.location) ?? textView.beginningOfDocument
        let rect = textView.caretRect(for: start)
        let maxOffset = max(textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom, -textView.adjustedContentInset.top)
        let target = min(max(rect.minY - textView.adjustedContentInset.top - 12, -textView.adjustedContentInset.top), maxOffset)
        textView.setContentOffset(CGPoint(x: 0, y: target), animated: true)
    }

    /// A style that breaks lines as the system's labels do, which keep Korean words whole; one made plainly does not.
    private static func paragraph() -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakStrategy = .standard
        return style
    }

    private func makeText() -> NSAttributedString {
        let text = NSMutableAttributedString()
        let body = DetailStyle.font(.body, size: 17, weight: .regular)
        let bodyStyle = Self.paragraph()
        bodyStyle.lineSpacing = 4
        bodyStyle.paragraphSpacing = 14
        let bulletStyle = Self.paragraph()
        bulletStyle.lineSpacing = 3
        bulletStyle.paragraphSpacing = 8
        bulletStyle.headIndent = 18
        bulletStyle.firstLineHeadIndent = 4
        bulletStyle.tabStops = [NSTextTab(textAlignment: .left, location: 18)]

        func add(_ string: String, _ attributes: [NSAttributedString.Key: Any]) {
            text.append(NSAttributedString(string: string, attributes: attributes))
        }
        func blocks(_ list: [GrokipediaArticle.Block]) {
            for block in list {
                switch block {
                case .paragraph(let paragraph):
                    add(paragraph + "\n", [.font: body, .foregroundColor: Theme.primaryText, .paragraphStyle: bodyStyle])
                case .bullet(let bullet):
                    add("•\t" + bullet + "\n", [.font: body, .foregroundColor: Theme.primaryText, .paragraphStyle: bulletStyle])
                }
            }
        }

        let titleStyle = Self.paragraph()
        titleStyle.paragraphSpacing = 6
        add(article.title + "\n", [.font: DetailStyle.font(.largeTitle, size: 30, weight: .heavy), .foregroundColor: Theme.primaryText, .paragraphStyle: titleStyle])
        let sourceStyle = Self.paragraph()
        sourceStyle.paragraphSpacing = 18
        add(String(localized: "From Grokipedia, the free encyclopedia") + "\n", [.font: DetailStyle.font(.footnote, size: 13, weight: .medium), .foregroundColor: Theme.secondaryText, .paragraphStyle: sourceStyle])
        blocks(article.lead)
        for section in article.sections {
            let headingStyle = Self.paragraph()
            headingStyle.paragraphSpacingBefore = section.level <= 2 ? 18 : 8
            headingStyle.paragraphSpacing = 8
            let size: CGFloat = section.level <= 2 ? 23 : (section.level == 3 ? 19 : 17)
            let start = text.length
            add(section.title + "\n", [
                .font: DetailStyle.font(section.level <= 2 ? .title2 : .headline, size: size, weight: section.level <= 2 ? .bold : .semibold),
                .foregroundColor: Theme.primaryText,
                .paragraphStyle: headingStyle,
                .accessibilityTextHeadingLevel: min(section.level, 6),
            ])
            if section.level <= 2 { chapterRanges.append((section.title, NSRange(location: start, length: section.title.utf16.count))) }
            blocks(section.blocks)
        }
        return text
    }
}

/// Pictures full screen, one page each, swiped sideways and closed with a swipe down or the close button.
@MainActor
final class ImageGalleryViewController: UIViewController, UIScrollViewDelegate {
    private let urls: [URL]
    private let start: Int
    private let images: ImageLoading
    private let pager = UIScrollView()
    private let row = UIStackView()
    private let counter = UILabel()
    private var loaded = Set<Int>()
    private var imageViews: [UIImageView] = []

    init(urls: [URL], start: Int, images: ImageLoading) {
        self.urls = urls
        self.start = start
        self.images = images
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.delegate = self
        pager.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pager)
        row.axis = .horizontal
        row.translatesAutoresizingMaskIntoConstraints = false
        pager.addSubview(row)
        NSLayoutConstraint.activate([
            pager.topAnchor.constraint(equalTo: view.topAnchor),
            pager.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pager.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pager.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            row.topAnchor.constraint(equalTo: pager.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: pager.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: pager.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: pager.contentLayoutGuide.trailingAnchor),
            row.heightAnchor.constraint(equalTo: pager.frameLayoutGuide.heightAnchor),
        ])
        for index in urls.indices {
            let image = UIImageView()
            image.contentMode = .scaleAspectFit
            image.isAccessibilityElement = true
            image.accessibilityLabel = String(localized: "Screenshot \(index + 1) of \(urls.count)")
            image.accessibilityIgnoresInvertColors = true
            row.addArrangedSubview(image)
            image.widthAnchor.constraint(equalTo: pager.frameLayoutGuide.widthAnchor).isActive = true
            imageViews.append(image)
        }

        var close = UIButton.Configuration.gray()
        close.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
        close.cornerStyle = .capsule
        close.baseForegroundColor = .white
        let closeButton = UIButton(configuration: close)
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(closeButton)

        counter.font = DetailStyle.font(.footnote, size: 13, weight: .semibold)
        counter.textColor = .white
        counter.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(counter)
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            closeButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            counter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            counter.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(close(_:)))
        swipe.direction = .down
        view.addGestureRecognizer(swipe)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if pager.contentOffset.x == 0, start > 0, pager.bounds.width > 0, loaded.isEmpty {
            pager.contentOffset.x = CGFloat(start) * pager.bounds.width
        }
        showPage()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { showPage() }

    @objc private func close(_ recognizer: UISwipeGestureRecognizer) { dismiss(animated: true) }

    private var currentPage: Int {
        guard pager.bounds.width > 0 else { return start }
        return min(max(Int((pager.contentOffset.x / pager.bounds.width).rounded()), 0), urls.count - 1)
    }

    private func showPage() {
        let page = currentPage
        counter.text = "\(page + 1) / \(urls.count)"
        for index in [page - 1, page, page + 1] where urls.indices.contains(index) && !loaded.contains(index) {
            loaded.insert(index)
            let url = urls[index]
            let scale = traitCollection.displayScale
            Task { [weak self] in
                guard let image = await self?.images.image(for: url, targetScale: scale) else { return }
                self?.imageViews[index].image = image
            }
        }
    }
}
