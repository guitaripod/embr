import AVKit
import Combine
import UIKit
import EmbrCore

/// The stream a viewer left behind, floating above the tab bar so it keeps playing while they browse
/// the app. It is the same player the channel page used, moved into a thumbnail: tapping the bar
/// reopens the page on that very stream, and closing it tears the player down for good.
@MainActor
final class FloatingPlayerController: UIViewController {
    var onExpand: (() -> Void)?

    private let bar = UIView()
    private let glass = Glass.view(cornerRadius: 30, tint: UIColor.black.withAlphaComponent(0.28))
    private let slot = UIView()
    private let avatarView = UIImageView()
    private let audioGlyph = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let liveDot = UIView()
    private let nameLabel = UILabel()
    private let titleLabel = UILabel()
    private let playButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)

    private var attached: VideoViewController?
    private var stateObservation: AnyCancellable?
    private var sessionObservation: AnyCancellable?
    private var isShown = false
    private var currentTitle = ""
    private var panStartY: CGFloat = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isHidden = true
        buildBar()
        sessionObservation = PlaybackSession.shared.changes
            .sink { [weak self] in
                MainActor.assumeIsolated { self?.sync() }
            }
    }

    private func buildBar() {
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        bar.addSubview(glass)
        glass.isUserInteractionEnabled = false

        slot.translatesAutoresizingMaskIntoConstraints = false
        slot.backgroundColor = .black
        slot.layer.cornerRadius = 10
        slot.layer.cornerCurve = .continuous
        slot.clipsToBounds = true
        bar.addSubview(slot)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.isHidden = true
        slot.addSubview(avatarView)

        audioGlyph.translatesAutoresizingMaskIntoConstraints = false
        audioGlyph.image = UIImage(
            systemName: "waveform",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        )
        audioGlyph.tintColor = .white
        audioGlyph.isHidden = true
        slot.addSubview(audioGlyph)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = .white
        spinner.hidesWhenStopped = true
        slot.addSubview(spinner)

        liveDot.translatesAutoresizingMaskIntoConstraints = false
        liveDot.backgroundColor = Theme.liveDot
        liveDot.layer.cornerRadius = 3
        liveDot.setContentHuggingPriority(.required, for: .horizontal)

        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        titleLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.numberOfLines = 1

        let nameRow = UIStackView(arrangedSubviews: [liveDot, nameLabel])
        nameRow.axis = .horizontal
        nameRow.spacing = 6
        nameRow.alignment = .center

        let textStack = UIStackView(arrangedSubviews: [nameRow, titleLabel])
        textStack.axis = .vertical
        textStack.spacing = 1
        textStack.alignment = .fill
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        configureButton(playButton, symbol: "pause.fill", label: String(localized: "Pause"))
        playButton.addAction(UIAction { [weak self] _ in
            Haptics.impact(.light)
            self?.attached?.togglePlayPause()
        }, for: .touchUpInside)

        configureButton(closeButton, symbol: "xmark", label: String(localized: "Close Player"))
        closeButton.addAction(UIAction { [weak self] _ in
            Haptics.impact(.medium)
            self?.dismissSession()
        }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [slot, textStack, playButton, closeButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.setCustomSpacing(10, after: slot)
        row.setCustomSpacing(4, after: textStack)
        bar.addSubview(row)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.delegate = self
        bar.addGestureRecognizer(tap)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        bar.addGestureRecognizer(pan)

        bar.addInteraction(UIContextMenuInteraction(delegate: self))
        bar.isAccessibilityElement = false
        slot.isAccessibilityElement = false

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            glass.topAnchor.constraint(equalTo: bar.topAnchor),
            glass.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: bar.bottomAnchor),

            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -6),
            row.topAnchor.constraint(equalTo: bar.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -4),

            slot.widthAnchor.constraint(equalToConstant: 88),
            slot.heightAnchor.constraint(equalToConstant: 52),
            avatarView.topAnchor.constraint(equalTo: slot.topAnchor),
            avatarView.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            avatarView.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            avatarView.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
            audioGlyph.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            audioGlyph.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            liveDot.widthAnchor.constraint(equalToConstant: 6),
            liveDot.heightAnchor.constraint(equalToConstant: 6)
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: FloatingPlayerController, _) in
            controller.updateGlassBorder()
        }
        updateGlassBorder()
    }

    private func updateGlassBorder() {
        glass.layer.borderWidth = 0.5
        glass.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
    }

    private func configureButton(_ button: UIButton, symbol: String, label: String) {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .glass()
        } else {
            configuration = .plain()
        }
        configuration.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        configuration.baseForegroundColor = .white
        configuration.contentInsets = .zero
        button.configuration = configuration
        button.accessibilityLabel = label
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 38),
            button.heightAnchor.constraint(equalToConstant: 38)
        ])
    }

    /// Keeps the bar in step with the session: a new player is attached, a player taken back by its
    /// page is let go, and an empty session hides the bar.
    private func sync() {
        guard let player = PlaybackSession.shared.player, let channel = PlaybackSession.shared.channel, carriesSession else {
            detach()
            setShown(false)
            return
        }
        if attached !== player {
            detach()
            attach(player)
        }
        apply(channel)
        applyState(player.currentState)
        setShown(true)
    }

    /// Whether this window's bar carries the stream: the one it was handed to in, or any when no window was named.
    private var carriesSession: Bool {
        guard let scene = PlaybackSession.shared.scene, let own = view.window?.windowScene else { return true }
        return scene === own
    }

    private func attach(_ player: VideoViewController) {
        player.setMiniPlayerMode(true)
        addChild(player)
        player.view.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(player.view)
        NSLayoutConstraint.activate([
            player.view.topAnchor.constraint(equalTo: slot.topAnchor),
            player.view.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            player.view.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            player.view.bottomAnchor.constraint(equalTo: slot.bottomAnchor)
        ])
        player.didMove(toParent: self)
        attached = player
        stateObservation = player.player.statePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated { self?.applyState(state) }
            }
        slot.bringSubviewToFront(avatarView)
        slot.bringSubviewToFront(audioGlyph)
        slot.bringSubviewToFront(spinner)
        updateAudioAppearance()
    }

    private func detach() {
        stateObservation = nil
        guard let attached else { return }
        if attached.view.superview === slot {
            attached.view.removeFromSuperview()
        }
        attached.removeFromParent()
        self.attached = nil
    }

    private func apply(_ channel: PlaybackSession.Channel) {
        nameLabel.text = channel.name
        currentTitle = channel.title
        titleLabel.text = channel.title
        titleLabel.isHidden = channel.title.isEmpty
        avatarView.image = channel.avatar ?? UIImage(systemName: "person.crop.circle.fill")
        bar.accessibilityLabel = channel.title.isEmpty
            ? channel.name
            : "\(channel.name), \(channel.title)"
        updateAudioAppearance()
    }

    private func applyState(_ state: VideoState) {
        let playing = state == .playing
        setPlayButton(playing: playing)
        switch state {
        case .loading, .buffering:
            spinner.startAnimating()
        default:
            spinner.stopAnimating()
        }
        switch state {
        case .ended: titleLabel.text = String(localized: "Stream ended")
        case .error: titleLabel.text = String(localized: "Playback stopped")
        default: titleLabel.text = currentTitle
        }
        liveDot.isHidden = !playing
    }

    private func setPlayButton(playing: Bool) {
        var configuration = playButton.configuration ?? .plain()
        configuration.image = UIImage(
            systemName: playing ? "pause.fill" : "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        playButton.configuration = configuration
        playButton.accessibilityLabel = playing ? String(localized: "Pause") : String(localized: "Play")
    }

    /// Audio alone has no picture to show, so the thumbnail becomes the channel's avatar rather
    /// than a black rectangle.
    private func updateAudioAppearance() {
        let audioOnly = attached?.isAudioOnly ?? PlaybackSession.shared.isAudioOnly
        avatarView.isHidden = !audioOnly
        audioGlyph.isHidden = !audioOnly
        slot.backgroundColor = audioOnly ? Theme.surfaceElevated : .black
    }

    private func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown {
            view.isHidden = false
            view.alpha = 0
            view.transform = CGAffineTransform(translationX: 0, y: 26)
            animateIn()
        } else {
            animateOut()
        }
    }

    private func animateIn() {
        let changes = {
            self.view.alpha = 1
            self.view.transform = .identity
        }
        guard !Motion.reduced else {
            changes()
            return
        }
        UIView.animate(
            withDuration: 0.34,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.2,
            options: [.allowUserInteraction, .beginFromCurrentState],
            animations: changes
        )
    }

    private func animateOut() {
        let changes = {
            self.view.alpha = 0
            self.view.transform = CGAffineTransform(translationX: 0, y: 26)
        }
        let finish = { [weak self] in
            guard let self, !self.isShown else { return }
            self.view.isHidden = true
            self.view.transform = .identity
        }
        guard !Motion.reduced else {
            changes()
            finish()
            return
        }
        UIView.animate(
            withDuration: 0.22,
            delay: 0,
            options: [.curveEaseIn, .allowUserInteraction, .beginFromCurrentState],
            animations: changes,
            completion: { _ in finish() }
        )
    }

    @objc private func handleTap() {
        guard attached != nil else { return }
        Haptics.impact(.light)
        onExpand?()
    }

    private func dismissSession() {
        PlaybackSession.shared.stop()
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let translation = max(0, recognizer.translation(in: view).y)
        switch recognizer.state {
        case .began:
            panStartY = 0
            Haptics.prepareImpact(.light)
        case .changed:
            view.transform = CGAffineTransform(translationX: 0, y: translation)
            view.alpha = 1 - min(translation / 220, 0.55)
        case .ended, .cancelled, .failed:
            let velocity = recognizer.velocity(in: view).y
            if translation > 70 || velocity > 550 {
                Haptics.impact(.light)
                dismissSession()
            } else {
                UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut]) {
                    self.view.transform = .identity
                    self.view.alpha = 1
                }
            }
        default:
            break
        }
    }
}

extension FloatingPlayerController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !touch.isOnControl
    }
}

extension FloatingPlayerController: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let channel = PlaybackSession.shared.channel else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.menu(for: channel)
        }
    }

    private func menu(for channel: PlaybackSession.Channel) -> UIMenu {
        let audioOnly = PlaybackSession.shared.isAudioOnly
        return UIMenu(children: [
            UIAction(title: String(localized: "Open Channel"), image: UIImage(systemName: "arrow.up.forward.app")) { [weak self] _ in
                Haptics.selection()
                self?.onExpand?()
            },
            UIAction(
                title: audioOnly ? String(localized: "Show Video") : String(localized: "Audio Only"),
                image: UIImage(systemName: audioOnly ? "tv" : "speaker.wave.2"),
                state: audioOnly ? .on : .off
            ) { [weak self] _ in
                Haptics.selection()
                guard let player = self?.attached else { return }
                player.setAudioOnly(!audioOnly)
                self?.updateAudioAppearance()
            },
            UIAction(title: String(localized: "Close Player"), image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
                Haptics.impact(.medium)
                self?.dismissSession()
            }
        ])
    }
}
