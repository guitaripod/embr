import EmbrCore
import MidgarCore
import UIKit

/// Writes the line of chat that goes with a link: the page it goes with, the line as the friend will see it with the
/// channel's emotes moving, a field, and the emotes to tap. An answer to a friend's link carries what they wrote before it.
/// The words live in the link itself and nowhere else.
@MainActor
final class ShareComposerViewController: UIViewController {
    static let nameKey = "embr.share.name"
    /// The words half of Twitch's chats are made of, offered first where a channel has them.
    private static let classics = [
        "KEKW", "OMEGALUL", "LUL", "catJAM", "Pog", "PogU", "PogChamp", "POGGERS", "Sadge", "monkaS", "PepeLaugh", "GIGACHAD", "EZ", "Clap",
        "Aware", "WICKED", "PauseChamp", "peepoHappy", "Kappa", "4Head", "BibleThump", "HeyGuys", "ResidentSleeper", "NotLikeThis",
    ]

    private let page: SharePage
    private let earlier: [SharedLine]
    private let lines = ChatLinesView(look: ChatLinesView.Look(fontSize: 16))
    private let artwork = UIImageView()
    private let titleLabel = UILabel()
    private let addressLabel = UILabel()
    private let field = UITextField()
    private let nameField = UITextField()
    private let noteLabel = UILabel()
    private let shareButton = UIButton(configuration: .filled())
    private var emoteRow: ShareEmoteRow?
    private let content = UIStackView()
    private let scroll = UIScrollView()
    private let fields = UIStackView()
    private var pageHeight: CGFloat = 0
    private var catalog = EmoteCatalog()
    private var loadTask: Task<Void, Never>?

    init(page: SharePage, answering earlier: [SharedLine] = []) {
        self.page = page
        self.earlier = Array(earlier.suffix(SharedLine.limit - 1))
        super.init(nibName: nil, bundle: nil)
        title = earlier.isEmpty
            ? String(localized: "Chat Message", comment: "Title of the page that writes a line of chat to send with a link")
            : String(localized: "Reply")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { loadTask?.cancel() }

    static func present(for page: SharePage, answering earlier: [SharedLine] = [], from host: UIViewController) {
        let navigation = UINavigationController(rootViewController: ShareComposerViewController(page: page, answering: earlier))
        ChatCardSheet.configure(navigation, detents: [.large()])
        host.present(navigation, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.groupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        setUpContent()
        setUpFields()
        showPage()
        refresh()
        loadTask = Task { [weak self] in await self?.load() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("share_line", feature: true)
        field.becomeFirstResponder()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scroll.bounds.height != pageHeight else { return }
        pageHeight = scroll.bounds.height
        keepFieldsInView()
    }

    /// What is being written stays above the keyboard, also when a line that wraps makes the card over it higher: both fields
    /// where there is room for them, else the one in use.
    private func keepFieldsInView() {
        guard let input = [field, nameField].first(where: \.isFirstResponder) else { return }
        scroll.layoutIfNeeded()
        let room = scroll.bounds.inset(by: scroll.adjustedContentInset).height
        let gap = content.customSpacing(after: fields), shown: UIView = fields.bounds.height + 2 * gap <= room ? fields : input
        scroll.scrollRectToVisible(scroll.convert(shown.bounds, from: shown).insetBy(dx: 0, dy: -gap), animated: false)
    }

    #if DEBUG
    func write(_ words: String, signed name: String) {
        field.text = words
        nameField.text = name
        refresh()
    }
    #endif

    private var line: SharedLine? { SharedLine(name: nameField.text, text: field.text ?? "") }

    private func refresh() {
        let text = field.text ?? ""
        let refusal = SharedLine.refusal(of: text)
        var shown = earlier.enumerated().map { $1.message(at: $0) }
        if refusal != .empty || earlier.isEmpty {
            let words = refusal == .empty ? String(localized: "that was insane", comment: "Example of a chat message about a stream") : text
            shown.append(.shared(by: nameField.text.flatMap(SharedLine.name), saying: words, at: earlier.count))
        }
        lines.show(shown, catalog: catalog)
        lines.alpha = line == nil && earlier.isEmpty ? 0.45 : 1
        shareButton.isEnabled = line != nil
        noteLabel.text = Self.note(for: refusal, length: text.unicodeScalars.count)
        noteLabel.textColor = refusal == nil || refusal == .empty ? Theme.secondaryText : NoticePalette.problem.color
        keepFieldsInView()
    }

    private static func note(for refusal: SharedLine.Refusal?, length: Int) -> String {
        switch refusal {
        case .link: String(localized: "Links, handles and phone numbers stay out of shared pages.", comment: "Why a line of chat cannot go with a link")
        case .unkind: String(localized: "That word stays out of shared pages.", comment: "Why a line of chat cannot go with a link")
        case .tooLong: String(localized: "\(length) of \(SharedLine.textLimit) characters", comment: "How long the written line is and how long it may be")
        case .empty, nil: String(localized: "Your friend sees it on the page, emotes and all.", comment: "Under the field that writes a line of chat to go with a link")
        }
    }

    private func insert(_ word: String) {
        Haptics.selection()
        let text = field.text ?? ""
        field.text = text + (text.isEmpty || text.hasSuffix(" ") ? "" : " ") + word + " "
        refresh()
    }

    private func share() {
        guard let line else { return }
        if let name = line.name { UserDefaults.standard.set(name, forKey: Self.nameKey) }
        view.endEditing(true)
        let host = presentingViewController
        let (page, lines) = (page, earlier + [line])
        dismiss(animated: true) {
            guard let host else { return }
            ShareSheet.present(page, lines: lines, from: host.topmostPresented)
        }
    }

    private func load() async {
        if nameField.text?.isEmpty ?? true, let user = await AppContainer.shared.auth.currentUser(), nameField.text?.isEmpty ?? true {
            nameField.text = SharedLine.name(user.displayName)
            refresh()
        }
        if let url = page.artwork, let picture = await AppContainer.shared.images.image(for: url, targetScale: traitCollection.displayScale) {
            artwork.reveal(picture)
        }
        catalog = await page.emotes()
        guard !Task.isCancelled else { return }
        refresh()
        emoteRow?.show(Self.offered(from: catalog))
    }

    /// The emotes to answer with: the ones every chat knows, then the channel's own from the shortest word up.
    private static func offered(from catalog: EmoteCatalog) -> [Emote] {
        let known = classics.compactMap { catalog.lookup($0) }.filter { !$0.isZeroWidth }
        let taken = Set(known.map(\.name))
        let own = catalog.channel.values
            .filter { !$0.isZeroWidth && !taken.contains($0.name) }
            .sorted { ($0.name.count, $0.name) < ($1.name.count, $1.name) }
        return known + own.prefix(120)
    }

    private func showPage() {
        titleLabel.text = page.title
        addressLabel.text = page.link.spoken
        if let url = page.artwork, let cached = AppContainer.shared.images.cachedImage(for: url) { artwork.image = cached }
        artwork.isHidden = page.artwork == nil
    }

    private func setUpContent() {
        artwork.contentMode = .scaleAspectFill
        artwork.clipsToBounds = true
        artwork.layer.cornerRadius = 8
        artwork.layer.cornerCurve = .continuous
        artwork.backgroundColor = Theme.surfaceElevated
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 2
        addressLabel.font = .preferredFont(forTextStyle: .footnote)
        addressLabel.adjustsFontForContentSizeCategory = true
        addressLabel.textColor = Theme.secondaryText
        addressLabel.lineBreakMode = .byTruncatingMiddle
        let words = UIStackView(arrangedSubviews: [titleLabel, addressLabel])
        words.axis = .vertical
        words.spacing = 3
        let head = UIStackView(arrangedSubviews: [artwork, words])
        head.spacing = 12
        head.alignment = .center
        head.isLayoutMarginsRelativeArrangement = true
        head.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        let rule = UIView()
        rule.backgroundColor = .separator
        let card = UIStackView(arrangedSubviews: [head, rule, lines])
        card.axis = .vertical
        card.spacing = 12
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 0, bottom: 12, trailing: 0)
        card.setCustomSpacing(8, after: rule)
        card.backgroundColor = Theme.groupedRow
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true

        content.axis = .vertical
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(card)
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        view.addSubview(scroll)
        let wide = content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32).aheadOfWords()
        NSLayoutConstraint.activate([
            artwork.widthAnchor.constraint(equalToConstant: 78),
            artwork.heightAnchor.constraint(equalToConstant: 52),
            rule.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            content.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            wide,
            scroll.upAndDownOnly(),
        ])
    }

    private func setUpFields() {
        field.placeholder = String(localized: "Say something", comment: "Placeholder of the field that writes a line of chat to go with a link")
        field.returnKeyType = .send
        nameField.placeholder = String(localized: "Your name, if you like", comment: "Placeholder of the optional name a line of chat is signed with")
        nameField.returnKeyType = .next
        nameField.textContentType = .nickname
        nameField.text = UserDefaults.standard.string(forKey: Self.nameKey)
        for input in [field, nameField] {
            input.font = .preferredFont(forTextStyle: .body)
            input.adjustsFontForContentSizeCategory = true
            input.autocorrectionType = .no
            input.clearButtonMode = .whileEditing
            input.delegate = self
            input.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .editingChanged)
        }
        for row in [Self.row(field, symbol: "text.bubble"), Self.row(nameField, symbol: "person")] { fields.addArrangedSubview(row) }
        fields.axis = .vertical
        fields.backgroundColor = Theme.groupedRow
        fields.layer.cornerRadius = 22
        fields.layer.cornerCurve = .continuous
        fields.clipsToBounds = true

        let emotes = ShareEmoteRow { [weak self] emote in self?.insert(emote.name) }
        emoteRow = emotes
        noteLabel.font = .preferredFont(forTextStyle: .footnote)
        noteLabel.adjustsFontForContentSizeCategory = true
        noteLabel.numberOfLines = 0
        let note = UIStackView(arrangedSubviews: [noteLabel])
        note.isLayoutMarginsRelativeArrangement = true
        note.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18)

        shareButton.configuration?.title = String(localized: "Share", comment: "Clip feed button")
        shareButton.configuration?.image = UIImage(systemName: "square.and.arrow.up")
        shareButton.configuration?.imagePadding = 8
        shareButton.configuration?.cornerStyle = .capsule
        shareButton.configuration?.buttonSize = .large
        shareButton.configuration?.baseBackgroundColor = Theme.accent
        shareButton.configuration?.baseForegroundColor = Theme.onAccent
        shareButton.accessibilityIdentifier = "share.line"
        shareButton.addAction(UIAction { [weak self] _ in self?.share() }, for: .primaryActionTriggered)

        for part in [emotes, fields, note, shareButton] as [UIView] { content.addArrangedSubview(part) }
        content.setCustomSpacing(8, after: fields)
    }

    private static func row(_ field: UITextField, symbol: String) -> UIView {
        let mark = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .body)))
        mark.tintColor = Theme.secondaryText
        mark.contentMode = .center
        mark.widthAnchor.constraint(equalToConstant: CGSize(width: 26, height: 26).grown(with: .body).width).isActive = true
        let row = UIStackView(arrangedSubviews: [mark, field])
        row.spacing = 10
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 12)
        field.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        return row
    }
}

extension ShareComposerViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === nameField { field.becomeFirstResponder() } else { share() }
        return false
    }
}

extension UIViewController {
    /// The page in front: this one, or whatever is presented over it.
    var topmostPresented: UIViewController {
        guard let presentedViewController, !presentedViewController.isBeingDismissed else { return self }
        return presentedViewController.topmostPresented
    }
}
