import UIKit

/// Asks once, after the viewer's first message on a stream whose language is not on the device yet, whether Embr should
/// tell them when the streamer reads their messages aloud, and shows the download that takes.
@MainActor
final class AnswerOfferCard: UIView {
    enum State: Equatable {
        case asking
        /// The language is on its way, from 0 to 1.
        case getting(String, Double)
        case ready
        case failed
    }

    var onTurnOn: (() -> Void)?
    var onNotNow: (() -> Void)?

    private let streamer: String
    private let icon = UIImageView()
    private let title = UILabel()
    private let text = UILabel()
    private let turnOn = UIButton(configuration: .filled())
    private let notNow = UIButton(configuration: .plain())
    private let progress = UIProgressView(progressViewStyle: .default)
    private lazy var buttons = UIStackView(arrangedSubviews: [notNow, turnOn])

    init(streamer: String) {
        self.streamer = streamer
        super.init(frame: .zero)
        accessibilityIdentifier = "chat.answers.offer"
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 4)
        layBack()
        layContent()
        show(.asking)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ state: State) {
        progress.isHidden = true
        buttons.isHidden = false
        switch state {
        case .asking:
            icon.image = UIImage(systemName: "checkmark.bubble.fill")
            title.text = AnswerCopy.offerTitle
            text.text = AnswerCopy.offer(streamer)
            turnOn.configuration?.title = AnswerCopy.turnOn
        case .getting(let language, let share):
            title.text = AnswerCopy.offerTitle
            text.text = AnswerCopy.getting(language)
            progress.isHidden = false
            progress.setProgress(Float(share), animated: share > 0)
            buttons.isHidden = true
        case .ready:
            text.text = AnswerCopy.ready
            buttons.isHidden = true
            if !Motion.reduced { icon.addSymbolEffect(.bounce) }
            UIAccessibility.post(notification: .announcement, argument: AnswerCopy.ready)
        case .failed:
            text.text = AnswerCopy.failed
            turnOn.configuration?.title = String(localized: "Try Again")
        }
    }

    private func layBack() {
        let back: UIView
        if Glass.isAvailable {
            back = Glass.view(cornerRadius: 20)
        } else {
            back = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
            back.layer.cornerRadius = 20
            back.layer.cornerCurve = .continuous
            back.clipsToBounds = true
        }
        back.isUserInteractionEnabled = false
        back.translatesAutoresizingMaskIntoConstraints = false
        addSubview(back)
        NSLayoutConstraint.activate([
            back.topAnchor.constraint(equalTo: topAnchor),
            back.bottomAnchor.constraint(equalTo: bottomAnchor),
            back.leadingAnchor.constraint(equalTo: leadingAnchor),
            back.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    private func layContent() {
        icon.tintColor = Theme.accent
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title3, scale: .medium)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        text.font = .preferredFont(forTextStyle: .footnote)
        text.textColor = Theme.secondaryText
        for label in [title, text] {
            label.adjustsFontForContentSizeCategory = true
            label.maximumContentSizeCategory = .accessibilityMedium
            label.numberOfLines = 0
        }
        progress.tintColor = Theme.accent
        turnOn.configuration?.cornerStyle = .capsule
        turnOn.configuration?.baseBackgroundColor = Theme.accent
        turnOn.configuration?.baseForegroundColor = Theme.onAccent
        turnOn.configuration?.buttonSize = .small
        notNow.configuration?.title = AnswerCopy.notNow
        notNow.configuration?.baseForegroundColor = Theme.secondaryText
        notNow.configuration?.buttonSize = .small
        turnOn.addAction(UIAction { [weak self] _ in self?.onTurnOn?() }, for: .primaryActionTriggered)
        notNow.addAction(UIAction { [weak self] _ in self?.onNotNow?() }, for: .primaryActionTriggered)
        buttons.spacing = 6
        let row = UIStackView(arrangedSubviews: [UIView(), buttons])
        let words = UIStackView(arrangedSubviews: [title, text, progress, row])
        words.axis = .vertical
        words.spacing = 4
        words.setCustomSpacing(8, after: text)
        let all = UIStackView(arrangedSubviews: [icon, words])
        all.alignment = .top
        all.spacing = 10
        all.translatesAutoresizingMaskIntoConstraints = false
        addSubview(all)
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            all.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
            all.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            all.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        ])
    }
}
