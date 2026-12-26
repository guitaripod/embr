import UIKit

/// The moving picture on top of Settings › Video › Floating Player: a stream's page is left for a room of Embr, then Embr
/// itself for the Home Screen, each doing what the viewer's own settings say. A choice that changes plays its half at once;
/// Reduce Motion shows how each of them ends instead.
@MainActor
final class FloatingDemoView: UIView {
    enum Half { case inEmbr, elsewhere }

    /// How many messages come while a half plays.
    static let arrivals = 3
    private static let period: TimeInterval = 5
    private static let heldPeriod: TimeInterval = 4.5

    private let stage = FloatingStageView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let store: SettingsStore
    private var half = Half.inEmbr
    private var generation = 0
    private lazy var detailHeight = detailLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)

    init(store: SettingsStore) {
        self.store = store
        super.init(frame: .zero)
        build()
        isAccessibilityElement = true
        accessibilityTraits = .image
        describe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        for (label, style, color) in [(titleLabel, UIFont.TextStyle.headline, Theme.primaryText), (detailLabel, .subheadline, Theme.secondaryText)] {
            label.font = .preferredFont(forTextStyle: style)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = color
            label.textAlignment = .center
            label.numberOfLines = 0
        }
        for view in [stage, titleLabel, detailLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let foot = detailLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        foot.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stage.centerXAnchor.constraint(equalTo: centerXAnchor),
            stage.heightAnchor.constraint(equalToConstant: stage.isPad ? 300 : 290),
            stage.widthAnchor.constraint(equalTo: stage.heightAnchor, multiplier: stage.aspect),
            stage.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            titleLabel.topAnchor.constraint(equalTo: stage.bottomAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            detailHeight,
            foot
        ])
    }

    /// Plays `half` now with the settings as they are, before the other one takes its turn.
    func play(_ half: Half) {
        self.half = half
        start()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window == nil ? stop() : start()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reserveRoomForWords()
    }

    /// Keeps the words at the height of the longest either half can say, so nothing under them moves as they change.
    private func reserveRoomForWords() {
        let size = CGSize(width: bounds.width - 40, height: .greatestFiniteMagnitude)
        guard size.width > 0, let font = detailLabel.font else { return }
        let sentences = LeavingStreamChoice.allCases.map(\.effect) + FloatingChatChoice.allCases.map(\.effect)
        let tallest = sentences.map { ceil(($0 as NSString).boundingRect(with: size, options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil).height) }.max() ?? 0
        guard abs(detailHeight.constant - tallest) > 0.5 else { return }
        detailHeight.constant = tallest
        sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? UICollectionViewCell }.first?.invalidateIntrinsicContentSize()
    }

    private func stop() {
        generation += 1
        stage.layer.removeAllAnimations()
    }

    private func start() {
        stop()
        guard window != nil else { return }
        let showing = half
        for label in [titleLabel, detailLabel] {
            UIView.transition(with: label, duration: 0.25, options: .transitionCrossDissolve) { self.describe() }
        }
        if Motion.reduced {
            stage.scene = Self.ending(of: showing, with: store.current)
        } else {
            showing == .inEmbr ? leavePage() : leaveApp()
        }
        at(Motion.reduced ? Self.heldPeriod : Self.period) {
            self.half = showing == .inEmbr ? .elsewhere : .inEmbr
            self.start()
        }
    }

    private func describe() {
        let settings = store.current
        titleLabel.text = half == .inEmbr ? String(localized: "In Embr") : String(localized: "In Other Apps")
        detailLabel.text = half == .inEmbr ? settings.leavingStream.effect : settings.floatingChat.effect
        accessibilityLabel = titleLabel.text
        accessibilityValue = detailLabel.text
    }

    /// How a half ends with the viewer's settings, which is also what the choices show.
    static func ending(of half: Half, with settings: Settings) -> FloatingStageView.Scene {
        var scene = FloatingStageView.Scene()
        scene.arrived = arrivals
        scene.lines = settings.floatingChatLines
        switch half {
        case .inEmbr:
            scene.player = switch settings.leavingStream {
            case .withChat: .open
            case .small: .small
            case .stop: .none
            }
        case .elsewhere:
            scene.isHome = true
            scene.chat = settings.floatingChat
            scene.isWindowSmall = settings.floatingChat != .off && !FloatingWindowSize().opensWide(with: settings.floatingWindowOpening)
        }
        return scene
    }

    private func leavePage() {
        let settings = store.current
        let end = Self.ending(of: .inEmbr, with: settings), rises = settings.floatingPlayerRisesEnabled
        var start = end
        (start.left, start.arrived) = (0, 0)
        if rises { start.player = .none }
        show(start)
        at(1) { self.change { $0.left = 1 } }
        if rises { at(1.25) { self.change { $0.player = end.player } } }
        letMessagesCome(from: 1.9)
    }

    private func leaveApp() {
        var start = Self.ending(of: .elsewhere, with: store.current)
        (start.floats, start.arrived) = (0, 0)
        show(start)
        at(1) { self.change { $0.floats = 1 } }
        letMessagesCome(from: 1.9)
    }

    private func letMessagesCome(from time: TimeInterval) {
        for index in 0..<Self.arrivals {
            at(time + Double(index) * 0.8) { self.change(duration: 0.3) { $0.arrived += 1 } }
        }
    }

    /// Fades to the beginning of a half, so the end of the other one does not jump.
    private func show(_ scene: FloatingStageView.Scene) {
        UIView.transition(with: stage, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            UIView.performWithoutAnimation { self.stage.scene = scene }
        }
    }

    private func at(_ time: TimeInterval, _ work: @escaping () -> Void) {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
            guard let self, self.generation == token else { return }
            work()
        }
    }

    private func change(duration: TimeInterval = 0.5, _ edit: @escaping (inout FloatingStageView.Scene) -> Void) {
        UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2, options: [.beginFromCurrentState, .allowUserInteraction]) {
            edit(&self.stage.scene)
        }
    }
}

extension LeavingStreamChoice {
    /// What the choice does, under the moving picture.
    var effect: String {
        switch self {
        case .withChat: String(localized: "The stream plays on with its chat.")
        case .small: String(localized: "The stream plays on in a single line.")
        case .stop: String(localized: "The stream stops when you leave its page.")
        }
    }
}

extension FloatingChatChoice {
    /// What the choice does in picture in picture, under the moving picture.
    var effect: String {
        switch self {
        case .below: String(localized: "The stream floats with its chat below.")
        case .beside: String(localized: "The stream floats with its chat beside it.")
        case .off: String(localized: "The stream floats without its chat.")
        }
    }

    /// The choice's name under its picture, where nothing else says that it is about the chat.
    var label: String {
        switch self {
        case .below: String(localized: "Chat Below", comment: "A choice for picture in picture: the chat under the picture")
        case .beside: String(localized: "Chat Beside", comment: "A choice for picture in picture: the chat next to the picture")
        case .off: String(localized: "No Chat", comment: "A choice for picture in picture: the picture alone")
        }
    }
}
