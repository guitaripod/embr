import EmbrCore
import UIKit

/// What a friend wrote on the link that was just opened, over the page it led to, with a way to answer. It leaves by itself,
/// or when swiped up; VoiceOver reads it and keeps it until it is dismissed.
final class SharedNoteView: UIView {
    private static let stays: Duration = .seconds(12)
    private static weak var current: SharedNoteView?

    private let page: SharePage
    private let written: [SharedLine]
    private let lines = ChatLinesView(look: ChatLinesView.Look(fontSize: 16))
    /// The list that moved down to make room, and moves back up when the note leaves.
    private weak var movedPage: UIViewController?
    private var leaving: Task<Void, Never>?
    private var loading: Task<Void, Never>?

    /// Shows the lines under the bar of the page they came with, once it is on screen; without any there is nothing to show.
    static func show(_ written: [SharedLine], on page: SharePage, over host: UIViewController) {
        guard !written.isEmpty else { return }
        Task { [weak host] in
            for _ in 0..<60 where host?.viewIfLoaded?.window == nil { try? await Task.sleep(for: .milliseconds(50)) }
            guard let host, let window = host.viewIfLoaded?.window else { return }
            place(SharedNoteView(written, on: page), over: host, in: window)
        }
    }

    /// The note belongs to the window, so it stays when the page is left, and then moves up to the window's own edge.
    private static func place(_ note: SharedNoteView, over host: UIViewController, in window: UIWindow) {
        current?.leave()
        let ownBar = host is ClipFeedViewController ? ClipFeedViewController.chromeButtonSide + ClipFeedViewController.chromeGap : 0
        let isOverList = host is LineupViewController
        let underBar = isOverList
            ? note.bottomAnchor.constraint(equalTo: host.view.safeAreaLayoutGuide.topAnchor, constant: -8)
            : note.topAnchor.constraint(equalTo: host.view.safeAreaLayoutGuide.topAnchor, constant: ownBar + 8)
        underBar.priority = .defaultHigh
        let underEdge = note.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 8)
        underEdge.priority = .defaultLow
        let snug = note.heightAnchor.constraint(equalToConstant: 0)
        snug.priority = .defaultLow + 10
        window.addSubview(note)
        let wide = note.widthAnchor.constraint(equalTo: window.safeAreaLayoutGuide.widthAnchor, constant: -24)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            wide,
            note.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            note.centerXAnchor.constraint(equalTo: window.safeAreaLayoutGuide.centerXAnchor),
            underBar, underEdge, snug,
            note.topAnchor.constraint(greaterThanOrEqualTo: window.safeAreaLayoutGuide.topAnchor, constant: 8),
        ])
        current = note
        if isOverList {
            note.layoutIfNeeded()
            note.movedPage = host
            host.additionalSafeAreaInsets.top = note.bounds.height + 16
        }
        note.arrive()
    }

    private init(_ written: [SharedLine], on page: SharePage) {
        self.written = written
        self.page = page
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        overrideUserInterfaceStyle = .dark
        accessibilityIdentifier = "shared.note"
        accessibilityViewIsModal = false
        setUpContent()
        let swipe = UISwipeGestureRecognizer(target: nil, action: nil)
        swipe.direction = .up
        swipe.addTarget(self, action: #selector(swiped))
        addGestureRecognizer(swipe)
        draw(with: EmoteCatalog())
        loading = Task { [weak self] in
            let catalog = await page.emotes()
            guard !Task.isCancelled else { return }
            self?.draw(with: catalog)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func draw(with catalog: EmoteCatalog) {
        lines.show(written.enumerated().map { $1.message(at: $0) }, catalog: catalog)
    }

    private func setUpContent() {
        let glass = Glass.view(cornerRadius: 24, tint: UIColor.black.withAlphaComponent(0.55))
        addSubview(glass)
        var answer = UIButton.Configuration.filled()
        answer.title = String(localized: "Reply")
        answer.cornerStyle = .capsule
        answer.buttonSize = .small
        answer.baseBackgroundColor = Theme.accent
        answer.baseForegroundColor = Theme.onAccent
        let reply = UIButton(configuration: answer, primaryAction: UIAction { [weak self] _ in self?.reply() })
        reply.setContentHuggingPriority(.required, for: .horizontal)
        reply.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [lines, reply])
        row.spacing = 4
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
    }

    private func arrive() {
        layoutIfNeeded()
        Haptics.notify(.success)
        UIAccessibility.post(notification: .screenChanged, argument: lines)
        if !Motion.reduced {
            transform = CGAffineTransform(translationX: 0, y: -140)
            UIView.animate(withDuration: 0.55, delay: 0.35, usingSpringWithDamping: 0.78, initialSpringVelocity: 0, options: .allowUserInteraction) {
                self.transform = .identity
            }
        }
        guard !UIAccessibility.isVoiceOverRunning else { return }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: Self.stays)
            guard !Task.isCancelled else { return }
            self?.leave()
        }
    }

    @objc private func swiped() { leave() }

    override func accessibilityPerformEscape() -> Bool {
        leave()
        return true
    }

    private func leave() {
        leaving?.cancel()
        loading?.cancel()
        isUserInteractionEnabled = false
        UIView.animate(withDuration: Motion.reduced ? 0.15 : 0.3, delay: 0, options: .curveEaseIn) {
            self.alpha = 0
            if !Motion.reduced { self.transform = CGAffineTransform(translationX: 0, y: -80) }
            self.movedPage?.additionalSafeAreaInsets.top = 0
            self.movedPage?.view.layoutIfNeeded()
        } completion: { _ in
            self.removeFromSuperview()
        }
    }

    private func reply() {
        guard let host = window?.rootViewController?.topmostPresented else { return }
        leave()
        ShareComposerViewController.present(for: page, answering: written, from: host)
    }
}
