import UIKit
import Combine
import EmbrCore
import MidgarCore

/// One whisper conversation as a sheet: the messages kept on this device, newest at the bottom, and a field to answer.
@MainActor
final class WhisperThreadViewController: UIViewController {
    private let partner: ActivityChannel
    private let center: WhisperCenter
    private let scroll = UIScrollView()
    private let column = UIStackView()
    private let field = UITextField()
    private let sendButton = UIButton(type: .system)
    private let note = UILabel()
    private var cancellables = Set<AnyCancellable>()
    private var shown: [String] = []
    private var words: [UILabel] = []
    private static let bubbleShare: CGFloat = 0.78
    private var pageHeight: CGFloat = 0
    var onOpenChannel: ((ChannelInfo) -> Void)?

    init(partner: ActivityChannel, center: WhisperCenter = .shared) {
        self.partner = partner
        self.center = center
        super.init(nibName: nil, bundle: nil)
        title = partner.name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "person.crop.circle"), primaryAction: UIAction { [weak self] _ in self?.openChannel() })
        navigationItem.leftBarButtonItem?.accessibilityLabel = String(localized: "Open Channel", comment: "Whisper conversation, opens the other person's channel")
        setUpViews()
        center.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        render()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        view.layoutIfNeeded()
        showNewest(animated: false)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        fitBubbles()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        followHeight()
    }

    /// A label goes on wrapping at the width it first had, so a conversation turned on its side kept its narrow bubbles.
    private func fitBubbles() {
        let room = (view.bounds.width - 32) * Self.bubbleShare - 24
        for label in words where label.preferredMaxLayoutWidth != room { label.preferredMaxLayoutWidth = room }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        center.openPartnerID = partner.id
        center.markRead(partner.id)
        MidgarSignals.noteScreen("whisper_thread")
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if center.openPartnerID == partner.id { center.openPartnerID = nil }
    }

    private func setUpViews() {
        column.axis = .vertical
        column.spacing = 6
        column.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(column)

        note.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        note.textColor = Theme.secondaryText
        note.numberOfLines = 0
        note.textAlignment = .center
        note.adjustsFontForContentSizeCategory = true
        note.text = String(localized: "Whispers that arrive while Embr is open are kept here for a month. Twitch does not let apps read older ones.", comment: "Whisper conversation, the note above the messages")
        column.addArrangedSubview(note)
        column.setCustomSpacing(16, after: note)

        field.placeholder = String(localized: "Whisper to \(partner.name)", comment: "Whisper conversation, the reply field")
        field.borderStyle = .none
        field.backgroundColor = Theme.surface
        field.layer.cornerRadius = 18
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.leftViewMode = .always
        field.returnKeyType = .send
        field.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16))
        field.adjustsFontForContentSizeCategory = true
        field.delegate = self
        sendButton.setImage(UIImage(systemName: "arrow.up.circle.fill"), for: .normal)
        sendButton.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 30), forImageIn: .normal)
        sendButton.tintColor = Theme.accent
        sendButton.accessibilityLabel = String(localized: "Send", comment: "Whisper conversation, send button")
        sendButton.addAction(UIAction { [weak self] _ in self?.send() }, for: .primaryActionTriggered)
        sendButton.keepOwnWidth()
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let bar = UIStackView(arrangedSubviews: [field, sendButton])
        bar.axis = .horizontal
        bar.spacing = 8
        bar.alignment = .center
        bar.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scroll)
        view.addSubview(bar)
        let keyboardTop = KeyboardAnchorView(filling: view, restsOnSafeArea: true).keyboardTop
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8),
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            column.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            column.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16),
            scroll.upAndDownOnly(),
            column.heightAnchor.constraint(greaterThanOrEqualTo: scroll.safeAreaLayoutGuide.heightAnchor, constant: -24),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            bar.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: keyboardTop, constant: -8),
        ])
    }

    private func render() {
        let messages = center.whispers.filter { $0.partner.id == partner.id }
        let fresh = messages.filter { !shown.contains($0.id) }
        guard !fresh.isEmpty else { return }
        if shown.isEmpty { column.addArrangedSubview(UIView()) }
        for message in fresh {
            let (row, box) = bubble(message)
            column.addArrangedSubview(row)
            box.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor, multiplier: Self.bubbleShare).isActive = true
            shown.append(message.id)
        }
        if center.openPartnerID == partner.id { center.markRead(partner.id) }
        fitBubbles()
        view.layoutIfNeeded()
        showNewest(animated: view.window != nil)
    }

    private func showNewest(animated: Bool) {
        scroll.layoutIfNeeded()
        scroll.setContentOffset(CGPoint(x: 0, y: lowestOffset(at: scroll.bounds.height)), animated: animated)
    }

    /// Where the page stands at its newest message, with room for `height` points of it.
    private func lowestOffset(at height: CGFloat) -> CGFloat {
        let inset = scroll.adjustedContentInset
        return max(-inset.top, scroll.contentSize.height - height + inset.bottom)
    }

    /// The newest message stays in sight when the keyboard takes part of the page, unless the reader has gone up from it.
    private func followHeight() {
        let height = scroll.bounds.height
        guard height != pageHeight else { return }
        let wasAtNewest = scroll.contentOffset.y >= lowestOffset(at: pageHeight) - 24
        pageHeight = height
        if wasAtNewest { showNewest(animated: false) }
    }

    private func bubble(_ message: Whisper) -> (row: UIView, box: UIView) {
        let label = UILabel()
        label.text = message.text
        label.numberOfLines = 0
        label.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 16))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = message.isOutgoing ? .white : Theme.primaryText
        label.translatesAutoresizingMaskIntoConstraints = false
        words.append(label)
        let box = UIView()
        box.backgroundColor = message.isOutgoing ? Theme.accent : Theme.surface
        box.layer.cornerRadius = 16
        box.layer.cornerCurve = .continuous
        box.addSubview(label)
        box.translatesAutoresizingMaskIntoConstraints = false
        let time = UILabel()
        time.text = message.at.formatted(date: .omitted, time: .shortened)
        time.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11))
        time.textColor = Theme.secondaryText
        time.adjustsFontForContentSizeCategory = true
        let stack = UIStackView(arrangedSubviews: [box, time])
        stack.axis = .vertical
        stack.spacing = 2
        stack.alignment = message.isOutgoing ? .trailing : .leading
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
        ])
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = message.isOutgoing
            ? String(localized: "You: \(message.text)", comment: "Activity, the last whisper in a conversation when the viewer sent it")
            : "\(partner.name): \(message.text)"
        return (stack, box)
    }

    private func send() {
        guard let text = field.text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        sendButton.isEnabled = false
        Task {
            defer { self.sendButton.isEnabled = true }
            do {
                try await center.send(text, to: partner)
                field.text = nil
                Haptics.selection()
            } catch {
                MidgarLog.notice("whisper not sent: \(error)", category: .chat)
                let alert = UIAlertController(
                    title: String(localized: "Whisper not sent", comment: "Whisper conversation, sending failed"),
                    message: Self.failure(error),
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: String(localized: "OK", comment: "Dismiss"), style: .default))
                present(alert, animated: true)
            }
        }
    }

    /// Twitch only lets accounts with a verified phone number whisper, and limits whispers to new people.
    private static func failure(_ error: Error) -> String {
        switch error as? APIError {
        case .unauthorized, .forbidden:
            String(localized: "Twitch only lets accounts with a verified phone number send whispers.", comment: "Whisper conversation, sending refused")
        case .rateLimited:
            String(localized: "Twitch limits how many whispers you can send. Try again in a minute.", comment: "Whisper conversation, too many whispers")
        default:
            String(localized: "Twitch did not take the whisper. Try again.", comment: "Whisper conversation, sending failed")
        }
    }

    private func openChannel() {
        let channel = ChannelInfo(id: partner.id, broadcasterLogin: partner.login, broadcasterName: partner.name, gameID: "", gameName: "", title: "", language: "", tags: [], isLive: false)
        let open = onOpenChannel
        dismiss(animated: true) { open?(channel) }
    }
}

extension WhisperThreadViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        send()
        return false
    }
}
