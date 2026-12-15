import Combine
import UIKit

/// The Clips player's settings: speed, what happens at the end of a clip, the skip and hold gestures, and
/// how the controls behave. Every change is saved at once and takes effect on the clip behind the sheet.
@MainActor
final class ClipPlayerSettingsViewController: SettingsPageViewController {
    private let onFinish: (() -> Void)?
    private var finished = false

    init(players: ClipPlayerWindow, onFinish: (() -> Void)? = nil) {
        self.onFinish = onFinish
        super.init(
            title: String(localized: "Player Settings", comment: "Clip player settings sheet title"),
            changes: players.settingsChanged.eraseToAnyPublisher()
        ) { _ in
            Self.sections(for: players)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak self] _ in self?.finish() }
        )
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            notifyFinished()
        }
    }

    private func finish() {
        dismiss(animated: true)
    }

    private func notifyFinished() {
        guard !finished else { return }
        finished = true
        onFinish?()
    }

    private static func sections(for players: ClipPlayerWindow) -> [SettingsSection] {
        let speed = SettingsItem(
            id: "clip.speed",
            title: String(localized: "Playback Speed", comment: "Clip player setting, speed"),
            icon: SettingsIcon(symbol: "speedometer", color: .systemPurple),
            kind: .slider(
                value: Double(players.rate),
                range: 0.5...2,
                step: 0.25,
                format: { ClipSpeedText.title(Float($0)) }
            ) { [weak players] value in
                players?.setRate(Float(value))
                Haptics.selection()
            }
        )
        let endBehavior = SettingsItem(
            id: "clip.endBehavior",
            title: String(localized: "When a Clip Ends", comment: "Clip player setting, what happens at the end"),
            icon: SettingsIcon(symbol: "repeat", color: .systemBlue),
            kind: .menu(
                value: players.endBehavior.title,
                choices: ClipEndBehavior.allCases.map { behavior in
                    SettingsChoice(title: behavior.title, isSelected: behavior == players.endBehavior) { [weak players] in
                        players?.setEndBehavior(behavior)
                        Haptics.selection()
                    }
                }
            )
        )
        let skip = SettingsItem(
            id: "clip.skip",
            title: String(localized: "Double-Tap Skip", comment: "Clip player setting, how far a double-tap skips"),
            icon: SettingsIcon(symbol: "arrow.left.arrow.right", color: .systemTeal),
            kind: .menu(
                value: ClipSpeedText.skip(players.skipInterval),
                choices: ClipPlayerWindow.skipChoices.map { seconds in
                    SettingsChoice(title: ClipSpeedText.skip(seconds), isSelected: seconds == players.skipInterval) { [weak players] in
                        players?.setSkipInterval(seconds)
                        Haptics.selection()
                    }
                }
            )
        )
        let hold = SettingsItem(
            id: "clip.hold",
            title: String(localized: "Hold for Speed", comment: "Clip player setting, how fast holding speeds a clip up"),
            icon: SettingsIcon(symbol: "forward.fill", color: .systemOrange),
            kind: .menu(
                value: ClipSpeedText.title(players.holdRate),
                choices: ClipPlayerWindow.holdRateChoices.map { rate in
                    SettingsChoice(title: ClipSpeedText.title(rate), isSelected: rate == players.holdRate) { [weak players] in
                        players?.setHoldRate(rate)
                        Haptics.selection()
                    }
                }
            )
        )
        let autoHide = SettingsItem(
            id: "clip.autoHide",
            title: String(localized: "Hide Controls", comment: "Clip player setting, when controls fade"),
            icon: SettingsIcon(symbol: "eye.slash.fill", color: .systemGray),
            kind: .menu(
                value: players.autoHide.title,
                choices: ClipControlAutoHide.allCases.map { option in
                    SettingsChoice(title: option.title, isSelected: option == players.autoHide) { [weak players] in
                        players?.setAutoHide(option)
                        Haptics.selection()
                    }
                }
            )
        )
        let muted = SettingsItem(
            id: "clip.muted",
            title: String(localized: "Mute Sound", comment: "Clip player setting, sound switch"),
            icon: SettingsIcon(symbol: "speaker.slash.fill", color: .systemPink),
            kind: .toggle(isOn: players.isMuted) { [weak players] isMuted in
                players?.setMuted(isMuted)
                Haptics.selection()
            }
        )
        return [
            SettingsSection(
                id: "clip.playback",
                header: String(localized: "Playback", comment: "Clip player settings section"),
                footer: String(localized: "Saved for every clip and applied as it plays.", comment: "Clip player settings footer"),
                items: [speed, endBehavior]
            ),
            SettingsSection(
                id: "clip.gestures",
                header: String(localized: "Gestures", comment: "Clip player settings section"),
                footer: String(localized: "Double-tap either side of a clip to skip. Press and hold the picture to play faster while held.", comment: "Clip player settings footer"),
                items: [skip, hold]
            ),
            SettingsSection(
                id: "clip.controls",
                header: String(localized: "Controls", comment: "Clip player settings section"),
                footer: String(localized: "Controls step aside while a clip plays. Tap the clip to bring them back, and pause to keep them up.", comment: "Clip player settings footer"),
                items: [autoHide, muted]
            ),
        ]
    }
}
