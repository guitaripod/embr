import EmbrCore
import LinkPresentation
import MidgarCore
import UIKit

/// Turns a chat message into a picture to send: the card as it will go out, how many of the messages before it come along, and
/// whether the names do. The picture leaves with the link to the stream, or to that moment of a past broadcast.
@MainActor
final class ChatPictureViewController: UIViewController {
    /// The piece of chat to draw. `messages` ends with the one that was picked, and reads oldest first.
    struct Scene {
        let messages: [ChatMessage]
        let catalog: EmoteCatalog
        let badges: BadgeCatalog
        let page: SharePage
    }

    static let lengths = [1, 3, 6]

    private let scene: Scene
    private let api: TwitchAPIProviding
    private let images: ImageLoading
    private let card = ChatPictureCard()
    private let frame = UIView()
    private let scrollView = UIScrollView()
    private let lengthControl: UISegmentedControl
    private let namesSwitch = UISwitch()
    private let shareButton = UIButton(configuration: .filled())
    private var frameWidth: NSLayoutConstraint?
    private var frameHeight: NSLayoutConstraint?
    private var loadTask: Task<Void, Never>?

    init(scene: Scene, api: TwitchAPIProviding = AppContainer.shared.api, images: ImageLoading = AppContainer.shared.images) {
        self.scene = scene
        self.api = api
        self.images = images
        lengthControl = UISegmentedControl(items: Self.lengths.map(String.init))
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Share Message", comment: "Title of the page that turns a chat message into a picture")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { loadTask?.cancel() }

    static func present(_ scene: Scene, from host: UIViewController) {
        let navigation = UINavigationController(rootViewController: ChatPictureViewController(scene: scene))
        ChatCardSheet.configure(navigation, detents: [.large()])
        host.present(navigation, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.groupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        setUpCard()
        setUpControls()
        describeRoom()
        drawLines()
        loadTask = Task { [weak self] in await self?.loadRoom() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("share_message", feature: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fitCard()
    }

    private var shownLength: Int { Self.lengths[max(0, lengthControl.selectedSegmentIndex)] }

    #if DEBUG
    func pose(length: Int, hidesNames: Bool) {
        if lengthControl.isEnabledForSegment(at: length) { lengthControl.selectedSegmentIndex = length }
        namesSwitch.isOn = hidesNames
        drawLines()
    }

    /// Leaves the picture as it would go out beside the logs.
    func writePicture() {
        guard let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.appending(path: "Logs") else { return }
        try? card.picture().pngData()?.write(to: logs.appending(path: "share-picture.png"))
    }
    #endif

    private func drawLines() {
        var messages = Array(scene.messages.suffix(shownLength))
        let picked = messages.last?.id
        if namesSwitch.isOn {
            messages = NamelessChat.hiding(messages, streamer: scene.page.room?.login ?? "") {
                String(localized: "Chatter \($0)", comment: "Stands for a person in a shared picture of chat with the names hidden: Chatter A, Chatter B")
            }
        }
        card.lines.show(messages.map { $0.legible(on: ChatPictureCard.page) }, catalog: scene.catalog, badges: scene.badges, marked: messages.count > 1 ? picked : nil)
        view.setNeedsLayout()
    }

    /// The card's head from what is known at once: the channel's name, and the moment of a past broadcast.
    private func describeRoom(avatar: UIImage? = nil, name: String? = nil, live: LiveStream? = nil) {
        let room = scene.page.room
        var detail: String?
        if case .video(_, let moment) = scene.page.link {
            detail = moment.map { [scene.page.title, ClipTime.string(TimeInterval($0))].dotted } ?? scene.page.title
        } else if let live {
            detail = live.gameName.isEmpty ? live.title : live.gameName
        }
        card.show(
            channel: name ?? room?.name ?? scene.page.title, avatar: avatar, detail: detail, isLive: live != nil,
            address: scene.page.link.spoken.components(separatedBy: "?")[0])
    }

    private func loadRoom() async {
        guard let room = scene.page.room else { return }
        async let person = try? api.user(login: room.login)
        async let streams = isLiveRoom ? (try? api.streams(userIDs: [room.id])) : nil
        let (user, live) = await (person ?? nil, streams?.first)
        guard !Task.isCancelled else { return }
        describeRoom(name: user?.displayName, live: live)
        guard let url = user?.profileImageURL, let picture = await images.image(for: url, targetScale: 3), !Task.isCancelled else { return }
        describeRoom(avatar: picture, name: user?.displayName, live: live)
    }

    private var isLiveRoom: Bool {
        if case .channel = scene.page.link { return true }
        return false
    }

    private func share() {
        Haptics.impact(.light)
        let picture = card.picture()
        let link = scene.page.link.url()
        let sheet = UIActivityViewController(
            activityItems: [ChatPictureItem(picture: picture, title: scene.page.title), ChatPictureLink(url: link)], applicationActivities: nil)
        sheet.completionWithItemsHandler = { [weak self] activity, completed, _, _ in
            guard completed, let self else { return }
            MidgarLog.info("shared \(self.shownLength) chat lines as a picture, names \(self.namesSwitch.isOn ? "hidden" : "shown"), through \(activity?.rawValue ?? "?")", category: .ui)
            self.dismiss(animated: true)
        }
        ShareSheet.point(sheet, at: shareButton, in: self)
        present(sheet, animated: true)
    }

    private func setUpCard() {
        scrollView.alwaysBounceVertical = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        frame.translatesAutoresizingMaskIntoConstraints = false
        frame.clipsToBounds = true
        frame.layer.cornerRadius = 22
        frame.layer.cornerCurve = .continuous
        frame.layer.borderWidth = 1
        frame.layer.borderColor = UIColor.white.withAlphaComponent(0.08).cgColor
        scrollView.addSubview(frame)
        card.translatesAutoresizingMaskIntoConstraints = true
        frame.addSubview(card)
        let width = frame.widthAnchor.constraint(equalToConstant: ChatPictureCard.width)
        let height = frame.heightAnchor.constraint(equalToConstant: 200)
        frameWidth = width
        frameHeight = height
        let centered = frame.centerYAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerYAnchor)
        centered.priority = .defaultLow
        NSLayoutConstraint.activate([
            width, height, centered,
            frame.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            frame.topAnchor.constraint(greaterThanOrEqualTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            scrollView.contentLayoutGuide.bottomAnchor.constraint(greaterThanOrEqualTo: frame.bottomAnchor, constant: 16),
            scrollView.contentLayoutGuide.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            scrollView.contentLayoutGuide.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    /// Sets the card to its own height and shows all of it, as large as the page has room for. A long one is only shrunk
    /// while its words stay readable and scrolls past that.
    private func fitCard() {
        let size = CGSize(width: ChatPictureCard.width, height: UIView.layoutFittingCompressedSize.height)
        card.lines.layoutIfNeeded()
        let height = card.systemLayoutSizeFitting(size, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let whole = max(0.72, (scrollView.bounds.height - 32) / max(1, height))
        let scale = min(1.15, whole, (scrollView.bounds.width - 32) / ChatPictureCard.width)
        guard scale > 0 else { return }
        card.transform = .identity
        card.bounds = CGRect(x: 0, y: 0, width: ChatPictureCard.width, height: height)
        card.transform = CGAffineTransform(scaleX: scale, y: scale)
        card.center = CGPoint(x: ChatPictureCard.width * scale / 2, y: height * scale / 2)
        frameWidth?.constant = ChatPictureCard.width * scale
        frameHeight?.constant = height * scale
    }

    private func setUpControls() {
        for index in Self.lengths.indices.dropFirst() {
            lengthControl.setEnabled(scene.messages.count > Self.lengths[index - 1], forSegmentAt: index)
        }
        lengthControl.selectedSegmentIndex = 0
        lengthControl.accessibilityLabel = String(localized: "Messages", comment: "How many chat messages a shared picture holds")
        lengthControl.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.drawLines()
        }, for: .valueChanged)
        namesSwitch.onTintColor = Theme.accent
        namesSwitch.accessibilityLabel = String(localized: "Hide Names", comment: "Leaves the chatters' names out of a shared picture of chat")
        namesSwitch.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.drawLines()
        }, for: .valueChanged)

        shareButton.configuration?.title = String(localized: "Share", comment: "Clip feed button")
        shareButton.configuration?.image = UIImage(systemName: "square.and.arrow.up")
        shareButton.configuration?.imagePadding = 8
        shareButton.configuration?.cornerStyle = .capsule
        shareButton.configuration?.buttonSize = .large
        shareButton.configuration?.baseBackgroundColor = Theme.accent
        shareButton.configuration?.baseForegroundColor = Theme.onAccent
        shareButton.accessibilityIdentifier = "share.picture"
        shareButton.addAction(UIAction { [weak self] _ in self?.share() }, for: .primaryActionTriggered)

        let rows = UIStackView(arrangedSubviews: [
            Self.row(String(localized: "Messages", comment: "How many chat messages a shared picture holds"), lengthControl),
            Self.row(String(localized: "Hide Names", comment: "Leaves the chatters' names out of a shared picture of chat"), namesSwitch),
        ])
        rows.axis = .vertical
        rows.backgroundColor = Theme.groupedRow
        rows.layer.cornerRadius = 22
        rows.layer.cornerCurve = .continuous
        rows.clipsToBounds = true
        let foot = UIStackView(arrangedSubviews: [rows, shareButton])
        foot.axis = .vertical
        foot.spacing = 14
        foot.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(foot)
        let wide = foot.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -32).aheadOfWords()
        NSLayoutConstraint.activate([
            wide,
            foot.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            foot.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            foot.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            lengthControl.widthAnchor.constraint(equalToConstant: 160),
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -8),
        ])
    }

    private static func row(_ title: String, _ control: UIView) -> UIView {
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.isAccessibilityElement = false
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, control])
        row.alignment = .center
        row.spacing = 12
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 14)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        return row
    }
}

/// The picture of chat for whatever takes one, with itself at the head of the share sheet.
private nonisolated final class ChatPictureItem: NSObject, UIActivityItemSource {
    private let picture: UIImage
    private let title: String

    init(picture: UIImage, title: String) {
        self.picture = picture
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { picture }

    func activityViewController(_ controller: UIActivityViewController, itemForActivityType activity: UIActivity.ActivityType?) -> Any? { picture }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        let provider = NSItemProvider(object: picture)
        metadata.imageProvider = provider
        metadata.iconProvider = provider
        return metadata
    }
}

/// The link beside the picture, only where one can travel with it: a message, a mail or a post, not the photo library or a
/// story.
private nonisolated final class ChatPictureLink: NSObject, UIActivityItemSource {
    private let url: URL

    private static let pictureOnly: Set<UIActivity.ActivityType> = [
        .saveToCameraRoll, .assignToContact, .print, .addToReadingList, .openInIBooks, .markupAsPDF, .copyToPasteboard,
    ]

    init(url: URL) { self.url = url }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { url }

    func activityViewController(_ controller: UIActivityViewController, itemForActivityType activity: UIActivity.ActivityType?) -> Any? {
        guard let activity else { return url }
        if Self.pictureOnly.contains(activity) || activity.rawValue.localizedCaseInsensitiveContains("instagram") { return nil }
        return url
    }
}
