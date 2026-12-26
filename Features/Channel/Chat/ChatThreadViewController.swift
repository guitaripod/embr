import Combine
import UIKit
import EmbrCore
import MidgarCore

/// One reply thread, live: the message it hangs from pinned on a card, every reply beside a line that runs down from it with
/// a dot in each speaker's color, and a field that replies into the thread. Replies arrive as chat brings them; a
/// swipe on one replies to it instead of to the first message.
@MainActor
final class ChatThreadViewController: UIViewController {
    var onTapUser: ((ChatUser, ChatMessage) -> Void)?
    var onTapLink: ((URL) -> Void)?

    private static let replyIndent: CGFloat = 24
    private static let spineX: CGFloat = 11
    private static let replySpacing: CGFloat = 8
    private static let foot: CGFloat = 8
    private static let head: CGFloat = 10
    private static let rootMaxHeight: CGFloat = 168
    private static let maxLength = 500

    private let viewModel: ChatViewModel
    private let rootID: String
    private let images: ImageLoading
    private let animator = EmoteAnimator.shared
    private let canReply: Bool
    private let currentUserLogin: String?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, ChatRow>!
    private var rootList: UICollectionView!
    private var rootDataSource: UICollectionViewDiffableDataSource<Int, ChatRow>!
    private var rootHeight: NSLayoutConstraint!
    private var items: [ChatRow] = []
    private var thread: ChatThreadRows?
    private var loadedWidth: CGFloat = 0
    private var reloadTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private let spine = UIView()
    private var dots: [String: UIView] = [:]
    /// The list is on its way to its newest reply, so it counts as being there.
    private var isGliding = false
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    private let composer = UIView()
    private let field = UITextField()
    private let sendButton = UIButton(type: .system)
    private let targetLabel = UILabel()
    private let targetClear = UIButton(type: .system)
    private let targetRow = UIStackView()
    private let hintLabel = UILabel()
    private var target: ChatMessage?
    private var sending = false

    init(viewModel: ChatViewModel, rootID: String, images: ImageLoading, canReply: Bool, currentUserLogin: String?) {
        self.viewModel = viewModel
        self.rootID = rootID
        self.images = images
        self.canReply = canReply
        self.currentUserLogin = currentUserLogin
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setUpTitle()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        setUpComposer()
        setUpList()
        viewModel.arrivalsSubject
            .filter { [rootID] messages in messages.contains { $0.reply != nil || $0.id == rootID } }
            .sink { [weak self] _ in self?.scheduleReload() }
            .store(in: &cancellables)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        settle()
        let width = collectionView.bounds.width
        guard width > 0, width != loadedWidth else { return }
        loadedWidth = width
        reload(announce: false)
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(title: String(localized: "Close Thread"), action: #selector(closeFromKeyboard), input: UIKeyCommand.inputEscape)]
    }

    @objc private func closeFromKeyboard() {
        dismiss(animated: true)
    }

    private func setUpTitle() {
        titleLabel.text = String(localized: "Thread")
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.font = .preferredFont(forTextStyle: .caption1)
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = Theme.secondaryText
        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        navigationItem.titleView = stack
    }

    private func setUpList() {
        setUpRoot()
        let layout = UICollectionViewCompositionalLayout { [weak self] _, environment in
            self?.section(width: environment.container.effectiveContentSize.width)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.transform = CGAffineTransform(scaleX: 1, y: -1)
        collectionView.contentInsetAdjustmentBehavior = .never // duo-audit:ignore flipped thread scrolled between its title and its composer inside a sheet
        collectionView.keyboardDismissMode = .interactive
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(collectionView, belowSubview: composer)

        spine.backgroundColor = Theme.secondaryText.withAlphaComponent(0.35)
        spine.layer.cornerRadius = 1
        spine.isHidden = true
        collectionView.addSubview(spine)

        let registration = cellRegistration(swipeReplies: canReply)
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, row in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: row)
        }

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: rootList.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            collectionView.bottomAnchor.constraint(equalTo: composer.topAnchor)
        ])
    }

    private func cellRegistration(swipeReplies: Bool) -> UICollectionView.CellRegistration<MessageCell, ChatRow> {
        UICollectionView.CellRegistration<MessageCell, ChatRow> { [weak self] cell, _, row in
            guard let self, let laidOut = row.laidOut else { return }
            cell.marksQuotedName = false
            cell.configure(with: laidOut, message: row.message, images: self.images, animator: self.animator)
            cell.onTapUser = { [weak self] user in self?.onTapUser?(user, row.message) }
            cell.onTapLink = { [weak self] url in self?.onTapLink?(url) }
            cell.onSwipeReply = swipeReplies ? { [weak self] in self?.replyTo(row.message) } : nil
        }
    }

    /// The first message stays pinned above the replies on a card of its own, scrolling inside it only when it is
    /// long, so the thread never loses what it is about.
    private func setUpRoot() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, environment in
            self?.rootSection(width: environment.container.effectiveContentSize.width)
        }
        rootList = UICollectionView(frame: .zero, collectionViewLayout: layout)
        rootList.backgroundColor = Theme.surface
        rootList.layer.cornerRadius = 14
        rootList.layer.cornerCurve = .continuous
        rootList.transform = CGAffineTransform(scaleX: 1, y: -1)
        rootList.contentInsetAdjustmentBehavior = .never // duo-audit:ignore pinned card inside a sheet, sized to its one message
        rootList.contentInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        rootList.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootList)
        let registration = cellRegistration(swipeReplies: false)
        rootDataSource = UICollectionViewDiffableDataSource(collectionView: rootList) { collectionView, indexPath, row in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: row)
        }
        rootHeight = rootList.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            rootList.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            rootList.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            rootList.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            rootHeight
        ])
    }

    private func rootSection(width: CGFloat) -> NSCollectionLayoutSection {
        let height = max(1, thread?.root?.laidOut?.height ?? 1)
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)))
        let group = NSCollectionLayoutGroup.vertical(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
            subitems: [item]
        )
        return NSCollectionLayoutSection(group: group)
    }

    /// Every reply at the frame it has in the thread, newest first, since the list is upside down like chat's.
    private func frames(width: CGFloat) -> [CGRect] {
        var y: CGFloat = 0
        return items.map { row in
            let height = row.laidOut?.height ?? 1
            let frame = CGRect(x: Self.replyIndent, y: y, width: max(1, width - Self.replyIndent), height: height)
            y += height + Self.replySpacing
            return frame
        }
    }

    private func section(width: CGFloat) -> NSCollectionLayoutSection {
        let frames = frames(width: width)
        let height = max(1, frames.last?.maxY ?? 1)
        let group = NSCollectionLayoutGroup.custom(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height))
        ) { _ in
            frames.map { NSCollectionLayoutGroupCustomItem(frame: $0) }
        }
        return NSCollectionLayoutSection(group: group)
    }

    /// Gathers what arrives within a moment into one look, which a chat full of replies cannot put off.
    private func scheduleReload() {
        guard reloadTask == nil else { return }
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self else { return }
            self.reloadTask = nil
            self.reload(announce: true)
        }
    }

    private func reload(announce: Bool) {
        let width = collectionView.bounds.width
        guard width > 0 else { return }
        Task { [weak self] in
            guard let self else { return }
            let rows = await self.viewModel.thread(self.rootID, rootWidth: max(self.rootList.bounds.width, width), replyWidth: width - Self.replyIndent)
            guard self.collectionView.bounds.width == width else { return }
            self.apply(rows, announce: announce, drawsAnew: !announce)
        }
    }

    /// A row that only changed its width is the same row to the list, so after a turn of the phone the messages stood drawn
    /// for the old width in places measured for the new one: `drawsAnew` has the list fill its cells again.
    private func apply(_ rows: ChatThreadRows?, announce: Bool, drawsAnew: Bool) {
        guard let rows else {
            if thread == nil { showGone() }
            return
        }
        let isFirst = thread == nil
        let previous = Set(items.map(\.id))
        let arrived = rows.replies.filter { !previous.contains($0.id) }
        let own = currentUserLogin?.lowercased()
        let places = visiblePlaces()
        let follows = isAtNewest || arrived.contains { $0.message.author.login.lowercased() == own }
        thread = rows
        items = rows.replies.reversed()
        hintLabel.isHidden = !rows.replies.isEmpty || !canReply
        updateTitle(rows, fades: !isFirst)
        updateComposerPlaceholder()
        UIView.performWithoutAnimation {
            applyRoot(rows.root, drawsAnew: drawsAnew)
            var snapshot = NSDiffableDataSourceSnapshot<Int, ChatRow>()
            snapshot.appendSections([0])
            snapshot.appendItems(items, toSection: 0)
            if drawsAnew {
                dataSource.applySnapshotUsingReloadData(snapshot)
            } else {
                dataSource.apply(snapshot, animatingDifferences: false)
            }
            collectionView.collectionViewLayout.invalidateLayout()
            view.layoutIfNeeded()
            settle()
        }
        if !isFirst, !drawsAnew {
            move(from: places, arrived: Set(arrived.map(\.id)), follows: follows)
        }
        if announce, arrived.contains(where: { $0.message.author.login.lowercased() != own }) {
            Haptics.selection()
        }
    }

    private func applyRoot(_ root: ChatRow?, drawsAnew: Bool) {
        let height = root.map { min(Self.rootMaxHeight, ($0.laidOut?.height ?? 0) + 12) } ?? 0
        rootHeight.constant = height
        rootList.isHidden = root == nil
        rootList.isScrollEnabled = (root?.laidOut?.height ?? 0) + 12 > Self.rootMaxHeight
        var snapshot = NSDiffableDataSourceSnapshot<Int, ChatRow>()
        snapshot.appendSections([0])
        snapshot.appendItems([root].compactMap { $0 }, toSection: 0)
        if drawsAnew {
            rootDataSource.applySnapshotUsingReloadData(snapshot)
        } else {
            rootDataSource.apply(snapshot, animatingDifferences: false)
        }
        rootList.collectionViewLayout.invalidateLayout()
    }

    private func updateTitle(_ rows: ChatThreadRows, fades: Bool) {
        let replies = String(localized: "\(rows.replies.count) replies")
        let people = String(localized: "\(rows.participantCount) people")
        let text = rows.replies.isEmpty ? people : [replies, people].dotted
        guard text != subtitleLabel.text else { return }
        if fades {
            UIView.transition(with: subtitleLabel, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.subtitleLabel.text = text
            }
        } else {
            subtitleLabel.text = text
        }
        navigationItem.titleView?.accessibilityLabel = String(localized: "Thread") + ", " + text
    }

    private func showGone() {
        subtitleLabel.text = String(localized: "This thread has left chat")
    }

    /// Keeps a short thread under its first message rather than at the foot of the sheet, a thread that stands at its
    /// newest reply there, and the line and its dots where the replies are.
    private func settle() {
        let content = collectionView.collectionViewLayout.collectionViewContentSize.height
        let inset = Self.foot + max(0, collectionView.bounds.height - Self.foot - Self.head - content)
        if abs(collectionView.contentInset.top - inset) > 0.5 {
            let stays = isAtNewest && !isGliding && !collectionView.isTracking
            collectionView.contentInset = UIEdgeInsets(top: inset, left: 0, bottom: Self.head, right: 0)
            if stays { collectionView.contentOffset.y = -inset }
        }
        placeDecorations()
    }

    private var isAtNewest: Bool {
        isGliding || collectionView.contentOffset.y <= 24 - collectionView.contentInset.top
    }

    /// Where the top of a reply stands on the page; the list is upside down.
    private func place(of frame: CGRect) -> CGFloat {
        collectionView.frame.maxY - (frame.maxY - collectionView.contentOffset.y)
    }

    private func visiblePlaces() -> [String: CGFloat] {
        let seen = collectionView.bounds
        return Dictionary(
            zip(items, frames(width: seen.width)).filter { $1.intersects(seen) }.map { ($0.id, place(of: $1)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Brings new replies in without a jump: what the reader sees stays where it stood, a new reply fades in under it as
    /// the line grows down to it, and only a thread longer than its page then glides on to its newest reply, unless the
    /// reader has gone back in it. Whatever changed its height eases the replies under it to their new place.
    private func move(from places: [String: CGFloat], arrived: Set<String>, follows: Bool) {
        let frames = frames(width: collectionView.bounds.width)
        let newest = -collectionView.contentInset.top
        if let index = items.firstIndex(where: { places[$0.id] != nil }), let before = places[items[index].id] {
            let wanted = collectionView.contentOffset.y + before - place(of: frames[index])
            let oldest = max(newest, collectionView.contentSize.height + collectionView.contentInset.bottom - collectionView.bounds.height)
            UIView.performWithoutAnimation {
                collectionView.contentOffset.y = min(max(wanted, newest), oldest)
                collectionView.layoutIfNeeded()
            }
        }
        for (index, row) in items.enumerated() {
            let layers = [collectionView.cellForItem(at: IndexPath(item: index, section: 0))?.layer, dots[row.id]?.layer].compactMap { $0 }
            if arrived.contains(row.id) {
                layers.forEach(Self.fadeIn)
                if !Motion.reduced { layers.forEach { Self.ease($0, by: -Self.rise) } }
            } else if let before = places[row.id], !Motion.reduced {
                let shift = place(of: frames[index]) - before
                if abs(shift) > 0.5 { layers.forEach { Self.ease($0, by: shift) } }
            }
        }
        growSpine(past: arrived)
        guard follows, collectionView.contentOffset.y > newest + 0.5 else { return }
        isGliding = !Motion.reduced
        collectionView.setContentOffset(CGPoint(x: 0, y: newest), animated: !Motion.reduced)
    }

    private static let rise: CGFloat = 14

    /// Starts a layer off its place by `distance` in the upside-down list and springs it back. It adds to whatever
    /// still moves the layer, so replies that come one after another never cut each other short.
    private static func ease(_ layer: CALayer, by distance: CGFloat) {
        let spring = CASpringAnimation(perceptualDuration: 0.4, bounce: 0)
        spring.preferredFrameRateRange = MidgarFrameRate.motion.range()
        spring.keyPath = "position.y"
        spring.isAdditive = true
        spring.fromValue = distance
        spring.toValue = 0
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: nil)
    }

    private static func fadeIn(_ layer: CALayer) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.preferredFrameRateRange = MidgarFrameRate.motion.range()
        fade.fromValue = 0
        fade.duration = 0.28
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "arrival")
    }

    /// Lets the line grow from the newest reply that was there down to the ones that came.
    private func growSpine(past arrived: Set<String>) {
        guard !Motion.reduced, !spine.isHidden, let first = items.first, arrived.contains(first.id),
              let known = items.first(where: { !arrived.contains($0.id) }), let start = dots[known.id]?.center.y else { return }
        let whole = spine.frame
        UIView.performWithoutAnimation {
            spine.frame = CGRect(x: whole.minX, y: start, width: whole.width, height: max(0, whole.maxY - start))
        }
        UIView.animate(springDuration: 0.4, bounce: 0, options: .allowUserInteraction) { self.spine.frame = whole }
    }

    private func placeDecorations() {
        let replyFrames = frames(width: collectionView.bounds.width)
        let centers = zip(replyFrames, items).map { frame, row in
            CGPoint(x: Self.spineX, y: frame.maxY - (row.laidOut.map(Self.nameLineMiddle) ?? 0))
        }
        spine.isHidden = centers.isEmpty
        if let lowest = centers.first?.y {
            let top = (replyFrames.last?.maxY ?? lowest) + collectionView.bounds.height
            spine.frame = CGRect(x: Self.spineX - 1, y: lowest, width: 2, height: max(0, top - lowest))
            collectionView.sendSubviewToBack(spine)
        }
        let present = Set(items.map(\.id))
        for (id, dot) in dots where !present.contains(id) {
            dot.removeFromSuperview()
            dots[id] = nil
        }
        for (center, row) in zip(centers, items) {
            let dot = dots[row.id] ?? makeDot(for: row.id)
            dot.center = center
            dot.backgroundColor = Theme.readableUsernameColor(row.message.author.color)
            dot.layer.borderColor = Theme.background.resolvedColor(with: traitCollection).cgColor
        }
    }

    /// How far under the top of a reply the middle of its name stands, where its dot belongs.
    private static func nameLineMiddle(_ laidOut: LaidOutMessage) -> CGFloat {
        let text = laidOut.attributedText
        let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil
        return laidOut.textOrigin.y + (font?.lineHeight ?? 20) / 2
    }

    private func makeDot(for id: String) -> UIView {
        let dot = UIView(frame: CGRect(x: 0, y: 0, width: 11, height: 11))
        dot.layer.cornerRadius = 5.5
        dot.layer.borderWidth = 2
        dot.isUserInteractionEnabled = false
        collectionView.addSubview(dot)
        dots[id] = dot
        return dot
    }

    private func setUpComposer() {
        composer.translatesAutoresizingMaskIntoConstraints = false
        composer.backgroundColor = Theme.background
        composer.isHidden = !canReply
        view.addSubview(composer)

        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.backgroundColor = Theme.surface
        field.layer.cornerRadius = 18
        field.layer.cornerCurve = .continuous
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.leftViewMode = .always
        field.returnKeyType = .send
        field.enablesReturnKeyAutomatically = true
        field.autocorrectionType = .yes
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in self?.updateSendButton() }, for: .editingChanged)

        sendButton.setImage(UIImage(systemName: "arrow.up.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30, weight: .semibold)), for: .normal)
        sendButton.tintColor = Theme.accent
        sendButton.accessibilityLabel = String(localized: "Send Reply")
        sendButton.addAction(UIAction { [weak self] _ in self?.send() }, for: .touchUpInside)
        sendButton.keepOwnWidth()

        targetLabel.font = .preferredFont(forTextStyle: .footnote)
        targetLabel.adjustsFontForContentSizeCategory = true
        targetLabel.textColor = Theme.secondaryText
        targetLabel.lineBreakMode = .byTruncatingTail
        targetClear.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        targetClear.tintColor = Theme.secondaryText
        targetClear.accessibilityLabel = String(localized: "Reply to the First Message")
        targetClear.addAction(UIAction { [weak self] _ in self?.replyTo(nil) }, for: .touchUpInside)
        targetClear.keepOwnWidth()
        targetRow.addArrangedSubview(targetLabel)
        targetRow.addArrangedSubview(targetClear)
        targetRow.spacing = 6
        targetRow.isHidden = true

        hintLabel.text = String(localized: "No replies yet. Start the thread.")
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.adjustsFontForContentSizeCategory = true
        hintLabel.textColor = Theme.secondaryText
        hintLabel.textAlignment = .center
        hintLabel.isHidden = true

        let fieldRow = UIStackView(arrangedSubviews: [field, sendButton])
        fieldRow.spacing = 8
        fieldRow.alignment = .center
        let stack = UIStackView(arrangedSubviews: [hintLabel, targetRow, fieldRow])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        composer.addSubview(stack)

        let bottom = canReply
            ? composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
            : composer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        NSLayoutConstraint.activate([
            composer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottom,
            stack.topAnchor.constraint(equalTo: composer.topAnchor, constant: canReply ? 8 : 0),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: composer.bottomAnchor, constant: canReply ? -8 : 0),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 36)
        ])
        if !canReply {
            stack.heightAnchor.constraint(equalToConstant: 0).isActive = true
            stack.isHidden = true
        }
        updateSendButton()
    }

    private func replyTo(_ message: ChatMessage?) {
        target = message.flatMap { $0.id == rootID ? nil : $0 }
        if let target {
            Haptics.impact(.light)
            targetLabel.text = String(localized: "Replying to \(target.author.displayName): \(target.plainText)")
        }
        UIView.animate(withDuration: Motion.reduced ? 0 : 0.2) {
            self.targetRow.isHidden = self.target == nil
            self.targetRow.alpha = self.target == nil ? 0 : 1
        }
        updateComposerPlaceholder()
        if message != nil { field.becomeFirstResponder() }
    }

    private func updateComposerPlaceholder() {
        let root = thread?.root?.message.author
        let isOwn = root != nil && root?.login.lowercased() == currentUserLogin?.lowercased()
        let name = target?.author.displayName ?? (isOwn ? nil : root?.displayName)
        field.placeholder = name.map { String(localized: "Reply to \($0)") } ?? String(localized: "Reply in thread")
    }

    private func updateSendButton() {
        let text = field.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        sendButton.isEnabled = !text.isEmpty && !sending
    }

    private func send() {
        let text = field.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, !sending else { return }
        let parent = target?.id ?? rootID
        sending = true
        updateSendButton()
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.sending = false
                self.updateSendButton()
            }
            do {
                let result = try await self.viewModel.send(text, replyingTo: parent)
                if result.isSent {
                    Haptics.impact(.light)
                    self.field.text = nil
                    self.replyTo(nil)
                } else {
                    self.showSendError(result.dropReason)
                }
            } catch {
                self.showSendError(error.localizedDescription)
            }
        }
    }

    private func showSendError(_ reason: String?) {
        Haptics.notify(.error)
        targetLabel.text = reason.map { String(localized: "Not sent: \($0)") } ?? String(localized: "Not sent")
        targetRow.isHidden = false
        targetRow.alpha = 1
    }
}

extension ChatThreadViewController: UICollectionViewDelegate {
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isGliding = false
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isGliding = false
    }
}

extension ChatThreadViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        send()
        return false
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let swapped = Range(range, in: current) else { return true }
        return current.replacingCharacters(in: swapped, with: string).count <= Self.maxLength
    }
}
