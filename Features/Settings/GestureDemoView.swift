import UIKit
import EmbrCore
import MidgarCore

/// The moving picture at the top of Settings › Full Screen › Gestures, as the Trackpad pane on a Mac plays each gesture
/// beside its switch: a sideways phone screen with a stream and its Overlay chat card, fingertips performing a gesture,
/// the screen answering as the viewer's own settings say, and the gesture's words beneath. It plays every gesture in turn,
/// and a tapped row plays that one. The screen inside is an illustration drawn by frame from a few numbers, so a scene
/// can be animated as a whole; Reduce Motion holds each gesture's still frame instead.
@MainActor
final class GestureDemoView: UIView {
    var gestures: FullscreenGestures = .standard {
        didSet {
            guard gestures != oldValue else { return }
            refreshCaption()
            setNeedsLayout()
        }
    }

    private struct Scene: Equatable {
        var cardWidth: CGFloat = 0.3
        var cardLeading = false
        var cardHidden = false
        var cardDragX: CGFloat = 0
        var band = false
        var cardDark = false
        var cardDim = false
        var cardShade: CGFloat?
        var zoomed = false
        var muted = false
        var menu = false
        var gripLit = false
        var emotes = false
        var chatPull: CGFloat = 0
    }

    private static let aspect: CGFloat = 2.05
    private static let period: TimeInterval = 3.6
    private static let emoteKeysShare: CGFloat = 0.36

    private let screen = UIView()
    private let picture = UIView()
    private let pictureGradient = CAGradientLayer()
    private let streamer = CAShapeLayer()
    private let card = UIView()
    private let cardLines = UIStackView()
    private let handle = UIView()
    private let grip = UIView()
    private let muteBadge = UIImageView()
    private let menuGhost = UIStackView()
    private let emoteKeys = UIStackView()
    private let fingers = [FingerDotView(), FingerDotView()]
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let offBadge = UILabel()
    private let content = UIStackView()
    private let caption = UIStackView()
    private lazy var captionHeight = caption.heightAnchor.constraint(equalToConstant: 0)

    private var scene = Scene()
    private var current: GestureDemo = .pictureDoubleTap
    private var featuredPlays = 0
    private var generation = 0
    private var isRunning = false

    init() {
        super.init(frame: .zero)
        buildScreen()
        buildCaption()
        isAccessibilityElement = true
        accessibilityTraits = .image
        refreshCaption()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Plays one gesture now, twice, before the tour carries on from it.
    func feature(_ demo: GestureDemo) {
        current = demo
        featuredPlays = 2
        start()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stop()
        } else if !isRunning {
            start()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reserveCaptionHeight()
        content.layoutIfNeeded()
        layoutScene()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pictureGradient.frame = picture.bounds
        drawStreamer()
        CATransaction.commit()
    }

    private func buildScreen() {
        screen.translatesAutoresizingMaskIntoConstraints = false
        screen.backgroundColor = .black
        screen.layer.cornerRadius = 18
        screen.layer.cornerCurve = .continuous
        screen.clipsToBounds = true
        screen.layer.borderWidth = 3
        screen.layer.borderColor = UIColor(white: 0.12, alpha: 1).cgColor
        pictureGradient.colors = [
            UIColor(red: 0.16, green: 0.08, blue: 0.36, alpha: 1).cgColor,
            UIColor(red: 0.55, green: 0.13, blue: 0.48, alpha: 1).cgColor,
            UIColor(red: 0.96, green: 0.45, blue: 0.2, alpha: 1).cgColor
        ]
        pictureGradient.startPoint = CGPoint(x: 0, y: 0)
        pictureGradient.endPoint = CGPoint(x: 1, y: 1)
        picture.layer.addSublayer(pictureGradient)
        streamer.fillColor = UIColor.black.withAlphaComponent(0.45).cgColor
        picture.layer.addSublayer(streamer)
        screen.addSubview(picture)
        buildCard()
        screen.addSubview(card)
        handle.backgroundColor = UIColor.white.withAlphaComponent(0.22)
        grip.backgroundColor = UIColor.white.withAlphaComponent(0.7)
        grip.layer.cornerRadius = 1.5
        handle.addSubview(grip)
        screen.addSubview(handle)
        muteBadge.image = UIImage(systemName: "speaker.slash.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
        muteBadge.tintColor = .white
        muteBadge.contentMode = .center
        muteBadge.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        muteBadge.layer.cornerRadius = 22
        muteBadge.alpha = 0
        screen.addSubview(muteBadge)
        buildMenuGhost()
        screen.addSubview(menuGhost)
        buildEmoteKeys()
        screen.addSubview(emoteKeys)
        fingers.forEach { screen.addSubview($0) }
        addSubview(screen)
    }

    private func buildCard() {
        card.layer.cornerRadius = 9
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.layer.borderColor = UIColor.white.withAlphaComponent(0.2).cgColor
        card.clipsToBounds = true
        cardLines.axis = .vertical
        cardLines.spacing = 5
        cardLines.translatesAutoresizingMaskIntoConstraints = false
        let names: [UIColor] = [.systemPink, .systemTeal, .systemYellow, .systemGreen, .systemPurple, .systemOrange, .systemBlue]
        for (index, color) in names.enumerated() {
            cardLines.addArrangedSubview(Self.chatLine(name: color, length: [0.9, 0.6, 0.75, 0.5, 0.85, 0.7, 0.55][index]))
        }
        card.addSubview(cardLines)
        NSLayoutConstraint.activate([
            cardLines.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 7),
            cardLines.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -7),
            cardLines.widthAnchor.constraint(lessThanOrEqualToConstant: 140),
            Self.preferred(cardLines.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -14)),
            cardLines.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8)
        ])
    }

    private static func preferred(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
        constraint.priority = .defaultHigh
        return constraint
    }

    private static func chatLine(name: UIColor, length: CGFloat) -> UIView {
        let row = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let nameBar = UIView()
        nameBar.backgroundColor = name
        nameBar.layer.cornerRadius = 2
        nameBar.translatesAutoresizingMaskIntoConstraints = false
        let textBar = UIView()
        textBar.backgroundColor = UIColor.white.withAlphaComponent(0.55)
        textBar.layer.cornerRadius = 2
        textBar.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(nameBar)
        row.addSubview(textBar)
        let width = textBar.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: length * 0.62)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 4),
            nameBar.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            nameBar.topAnchor.constraint(equalTo: row.topAnchor),
            nameBar.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            nameBar.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.26),
            textBar.leadingAnchor.constraint(equalTo: nameBar.trailingAnchor, constant: 3),
            textBar.topAnchor.constraint(equalTo: row.topAnchor),
            textBar.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            width,
            textBar.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor)
        ])
        return row
    }

    private func buildMenuGhost() {
        menuGhost.axis = .vertical
        menuGhost.spacing = 0
        menuGhost.backgroundColor = UIColor(white: 0.18, alpha: 0.96)
        menuGhost.layer.cornerRadius = 8
        menuGhost.layer.cornerCurve = .continuous
        menuGhost.clipsToBounds = true
        menuGhost.isLayoutMarginsRelativeArrangement = true
        menuGhost.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 5, leading: 7, bottom: 5, trailing: 7)
        for symbol in ["rectangle.slash", "circle.lefthalf.filled", "arrow.left.and.right", "arrow.left.arrow.right"] {
            let row = UIStackView()
            row.spacing = 5
            row.alignment = .center
            let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .semibold)))
            icon.tintColor = .white
            let bar = UIView()
            bar.backgroundColor = UIColor.white.withAlphaComponent(0.6)
            bar.layer.cornerRadius = 1.5
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.heightAnchor.constraint(equalToConstant: 3).isActive = true
            row.addArrangedSubview(icon)
            row.addArrangedSubview(bar)
            row.heightAnchor.constraint(equalToConstant: 13).isActive = true
            menuGhost.addArrangedSubview(row)
        }
        menuGhost.alpha = 0
    }

    /// The emote keyboard in small: two rows of faces.
    private func buildEmoteKeys() {
        emoteKeys.axis = .vertical
        emoteKeys.distribution = .fillEqually
        emoteKeys.backgroundColor = UIColor(white: 0.13, alpha: 1)
        emoteKeys.isLayoutMarginsRelativeArrangement = true
        emoteKeys.insetsLayoutMarginsFromSafeArea = false
        emoteKeys.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
        let symbols = ["face.smiling.inverse", "heart.fill", "flame.fill", "star.fill", "hand.thumbsup.fill", "bolt.fill", "pawprint.fill", "crown.fill"]
        let colors: [UIColor] = [.systemYellow, .systemPink, .systemOrange, .systemTeal, .systemBlue, .systemPurple, .systemGreen]
        for row in 0..<2 {
            let keys = UIStackView()
            keys.distribution = .fillEqually
            for column in symbols.indices {
                let icon = UIImageView(image: UIImage(
                    systemName: symbols[(column + row * 3) % symbols.count],
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                ))
                icon.tintColor = colors[(column + row * 2) % colors.count]
                icon.contentMode = .center
                keys.addArrangedSubview(icon)
            }
            emoteKeys.addArrangedSubview(keys)
        }
    }

    private func buildCaption() {
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.primaryText
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = Theme.secondaryText
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        offBadge.font = .preferredFont(forTextStyle: .caption1).withWeight(.semibold)
        offBadge.adjustsFontForContentSizeCategory = true
        offBadge.textColor = .white
        offBadge.text = String(localized: "Off").uppercased()
        offBadge.textAlignment = .center
        offBadge.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        offBadge.layer.cornerRadius = 9
        offBadge.clipsToBounds = true
        offBadge.alpha = 0
        offBadge.translatesAutoresizingMaskIntoConstraints = false
        screen.addSubview(offBadge)
        caption.addArrangedSubview(titleLabel)
        caption.addArrangedSubview(detailLabel)
        caption.addArrangedSubview(Self.filler())
        caption.axis = .vertical
        caption.spacing = 3
        let stack = content
        stack.addArrangedSubview(screen)
        stack.addArrangedSubview(caption)
        stack.axis = .vertical
        stack.spacing = 14
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let width = screen.widthAnchor.constraint(equalTo: stack.widthAnchor)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            width,
            screen.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            screen.heightAnchor.constraint(equalTo: screen.widthAnchor, multiplier: 1 / Self.aspect),
            caption.widthAnchor.constraint(equalTo: stack.widthAnchor),
            captionHeight,
            offBadge.topAnchor.constraint(equalTo: screen.topAnchor, constant: 10),
            offBadge.leadingAnchor.constraint(equalTo: screen.leadingAnchor, constant: 12),
            offBadge.heightAnchor.constraint(equalToConstant: 18),
            offBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 38)
        ])
    }

    /// Holds the caption at the height of the tallest one the tour shows at this width, so the row keeps one height while the captions change.
    private func reserveCaptionHeight() {
        let width = bounds.width - 40
        guard width > 0 else { return }
        [titleLabel, detailLabel].forEach { $0.preferredMaxLayoutWidth = width }
        let fit = CGSize(width: width, height: .greatestFiniteMagnitude)
        let tallest = GestureDemo.allCases.map { demo in
            Self.height(of: demo.motion, font: titleLabel.font, fitting: fit)
                + caption.spacing * 2
                + Self.height(of: demo.effect(gestures), font: detailLabel.font, fitting: fit)
        }.max() ?? 0
        guard abs(captionHeight.constant - tallest) > 0.5 else { return }
        captionHeight.constant = tallest
        enclosingCell?.invalidateIntrinsicContentSize()
    }

    private var enclosingCell: UICollectionViewCell? {
        sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? UICollectionViewCell }.first
    }

    private static func filler() -> UIView {
        let filler = UIView()
        filler.setContentHuggingPriority(.fittingSizeLevel, for: .vertical)
        filler.setContentCompressionResistancePriority(.fittingSizeLevel, for: .vertical)
        return filler
    }

    private static func height(of text: String, font: UIFont, fitting size: CGSize) -> CGFloat {
        ceil((text as NSString).boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).height)
    }

    private func refreshCaption() {
        titleLabel.text = current.motion
        detailLabel.text = current.effect(gestures)
        offBadge.alpha = current.isOn(gestures) ? 0 : 1
        accessibilityLabel = current.motion
        accessibilityValue = current.effect(gestures)
    }

    private func drawStreamer() {
        let bounds = picture.bounds
        guard bounds.width > 0 else { return }
        let path = UIBezierPath()
        let head = CGRect(x: bounds.width * 0.26, y: bounds.height * 0.36, width: bounds.height * 0.24, height: bounds.height * 0.24)
        path.append(UIBezierPath(ovalIn: head))
        path.append(UIBezierPath(
            roundedRect: CGRect(x: head.midX - bounds.height * 0.26, y: head.maxY + 4, width: bounds.height * 0.52, height: bounds.height * 0.5),
            cornerRadius: bounds.height * 0.2
        ))
        streamer.path = path.cgPath
    }

    /// Places every part of the illustration from the scene's numbers.
    private func layoutScene() {
        let size = screen.bounds.size
        guard size.width > 0 else { return }
        picture.bounds = CGRect(origin: .zero, size: size)
        picture.center = CGPoint(x: size.width / 2, y: size.height / 2)
        picture.transform = scene.zoomed ? CGAffineTransform(scaleX: 1.32, y: 1.32) : .identity
        let cardFrame = self.cardFrame(in: size)
        card.frame = cardFrame
        if let shade = scene.cardShade {
            card.backgroundColor = UIColor.black.withAlphaComponent(shade * 0.8)
        } else {
            card.backgroundColor = scene.cardDark ? UIColor.black.withAlphaComponent(0.62) : UIColor.white.withAlphaComponent(0.16)
        }
        card.alpha = scene.cardHidden ? 0 : (scene.cardDim ? 0.4 : 1)
        card.layer.cornerRadius = scene.band ? 0 : 9
        let handleX = scene.cardLeading ? cardFrame.maxX : cardFrame.minX
        handle.frame = CGRect(x: handleX - 0.5, y: cardFrame.minY, width: 1, height: cardFrame.height)
        handle.alpha = scene.band || scene.cardHidden ? 0 : 1
        grip.frame = CGRect(x: -1, y: cardFrame.height / 2 - 9, width: 3, height: 18)
        grip.backgroundColor = scene.gripLit ? Theme.accent : UIColor.white.withAlphaComponent(0.7)
        grip.transform = scene.gripLit ? CGAffineTransform(scaleX: 1.6, y: 1.3) : .identity
        cardLines.transform = CGAffineTransform(translationX: 0, y: -scene.chatPull * size.height)
        let keysHeight = size.height * Self.emoteKeysShare
        emoteKeys.frame = CGRect(x: 0, y: size.height - (scene.emotes ? keysHeight : 0), width: size.width, height: keysHeight)
        muteBadge.frame = CGRect(x: size.width * 0.42 - 22, y: size.height * 0.3 - 22, width: 44, height: 44)
        muteBadge.alpha = scene.muted ? 1 : 0
        let menuSize = CGSize(width: 74, height: 62)
        let menuX = scene.cardLeading ? handleX + 6 : handleX - menuSize.width - 6
        menuGhost.frame = CGRect(x: menuX, y: size.height / 2 - menuSize.height / 2, width: menuSize.width, height: menuSize.height)
        menuGhost.alpha = scene.menu ? 1 : 0
        menuGhost.transform = scene.menu ? .identity : CGAffineTransform(scaleX: 0.7, y: 0.7)
    }

    private func cardFrame(in size: CGSize) -> CGRect {
        if scene.band {
            let height = size.height * 0.4
            let lift = scene.emotes ? size.height * Self.emoteKeysShare : 0
            return CGRect(x: 0, y: size.height - height - lift, width: size.width, height: height)
        }
        let inset = size.height * 0.05
        let width = size.width * scene.cardWidth
        var x = scene.cardLeading ? inset : size.width - inset - width
        if scene.cardHidden { x = scene.cardLeading ? -width - 10 : size.width + 10 }
        x += scene.cardDragX * size.width
        return CGRect(x: x, y: inset, width: width, height: size.height - 2 * inset)
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: screen.bounds.width * x, y: screen.bounds.height * y)
    }

    /// Where the handle sits for the scene as it stands, in the screen's share of its width.
    private var handleShare: CGFloat {
        let size = screen.bounds.size
        guard size.width > 0 else { return 0.68 }
        let frame = cardFrame(in: size)
        return (scene.cardLeading ? frame.maxX : frame.minX) / size.width
    }

    private func start() {
        stop()
        guard window != nil else { return }
        isRunning = true
        play(current)
    }

    private func stop() {
        generation += 1
        isRunning = false
        layer.removeAllAnimations()
        fingers.forEach { $0.reset() }
    }

    private func play(_ demo: GestureDemo) {
        generation += 1
        current = demo
        fingers.forEach { $0.reset() }
        scene = initialScene(for: demo)
        layoutIfNeeded()
        layoutScene()
        UIView.transition(with: titleLabel, duration: 0.25, options: .transitionCrossDissolve) { self.refreshCaption() }
        if Motion.reduced {
            holdStill(demo)
        } else {
            perform(demo)
        }
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + (Motion.reduced ? 4.5 : Self.period)) { [weak self] in
            guard let self, self.generation == token, self.window != nil else { return }
            self.play(self.nextDemo())
        }
    }

    /// The demo after this one: the same again while a tapped row is still playing it, otherwise the next one in turn.
    private func nextDemo() -> GestureDemo {
        if featuredPlays > 1 {
            featuredPlays -= 1
            return current
        }
        featuredPlays = 0
        let all = GestureDemo.allCases
        let index = all.firstIndex(of: current) ?? 0
        return all[(index + 1) % all.count]
    }

    private func initialScene(for demo: GestureDemo) -> Scene {
        var start = Scene()
        switch demo {
        case .edgeSwipe:
            start.cardHidden = true
        case .handleDoubleTap:
            start.cardWidth = 0.42
        case .handleOpacity:
            start.cardShade = 0.3
        case .chatTwoFingerTap, .chatTwoFingerPull:
            start.band = true
        default:
            break
        }
        return start
    }

    private func at(_ time: TimeInterval, _ work: @escaping () -> Void) {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
            guard let self, self.generation == token else { return }
            work()
        }
    }

    private func change(duration: TimeInterval = 0.45, _ edit: @escaping (inout Scene) -> Void) {
        edit(&scene)
        UIView.animate(
            withDuration: duration,
            delay: 0,
            usingSpringWithDamping: 0.85,
            initialSpringVelocity: 0.2,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.layoutScene()
        }
    }

    /// The scene once a picture tap set to `action` has done its work.
    private func apply(_ action: PictureGestureAction, to scene: inout Scene) {
        switch action {
        case .toggleChat: scene.cardHidden = true
        case .nextLayout: scene.band = true
        case .zoom: scene.zoomed = true
        case .mute: scene.muted = true
        case .off: break
        }
    }

    private func perform(_ demo: GestureDemo) {
        let one = fingers[0]
        let two = fingers[1]
        let on = demo.isOn(gestures)
        switch demo {
        case .pictureDoubleTap, .pictureTwoFingerTap:
            let action = demo == .pictureDoubleTap ? gestures.pictureDoubleTap : gestures.pictureTwoFingerTap
            let double = demo == .pictureDoubleTap
            at(0.2) {
                one.touch(at: self.point(double ? 0.34 : 0.3, double ? 0.5 : 0.44))
                if !double { two.touch(at: self.point(0.4, 0.58)) }
            }
            at(0.45) { one.tap(); if !double { two.tap() } }
            if double { at(0.7) { one.tap() } }
            at(0.95) { if on { self.change { self.apply(action, to: &$0) } } }
            at(1.2) { one.lift(); two.lift() }
            at(2.7) { self.change { $0 = self.initialScene(for: demo) } }
        case .pinchToZoom:
            at(0.2) { one.touch(at: self.point(0.3, 0.44)); two.touch(at: self.point(0.38, 0.56)) }
            at(0.45) { one.move(to: self.point(0.16, 0.24), duration: 0.7); two.move(to: self.point(0.52, 0.78), duration: 0.7) }
            at(0.8) { if on { self.change(duration: 0.5) { $0.zoomed = true } } }
            at(1.35) { one.lift(); two.lift() }
            at(2.7) { self.change { $0.zoomed = false } }
        case .swipeBetweenLayouts:
            at(0.2) { one.touch(at: self.point(0.44, 0.38)); two.touch(at: self.point(0.44, 0.56)) }
            at(0.45) { one.move(to: self.point(0.16, 0.36), duration: 0.45); two.move(to: self.point(0.16, 0.54), duration: 0.45) }
            at(0.75) { if on { self.change { $0.band = true } } }
            at(1.0) { one.lift(); two.lift() }
            at(2.7) { self.change { $0 = self.initialScene(for: demo) } }
        case .cardPinch:
            at(0.2) { one.touch(at: self.point(0.8, 0.42)); two.touch(at: self.point(0.88, 0.58)) }
            at(0.45) {
                one.move(to: self.point(0.66, 0.36), duration: 0.7)
                two.move(to: self.point(0.92, 0.64), duration: 0.7)
                if on { self.change(duration: 0.7) { $0.cardWidth = 0.42 } }
            }
            at(1.35) { one.lift(); two.lift() }
            at(2.7) { self.change { $0.cardWidth = 0.3 } }
        case .cardMove:
            at(0.2) { one.touch(at: self.point(0.8, 0.42)); two.touch(at: self.point(0.88, 0.56)) }
            at(0.45) {
                one.move(to: self.point(0.26, 0.42), duration: 0.85)
                two.move(to: self.point(0.34, 0.56), duration: 0.85)
                if on { self.change(duration: 0.85) { $0.cardDragX = -0.54 } }
            }
            at(1.3) {
                one.lift()
                two.lift()
                if on { self.change { $0.cardDragX = 0; $0.cardLeading = true } }
            }
            at(2.7) { self.change { $0 = self.initialScene(for: demo) } }
        case .cardTwoFingerTap:
            let action = gestures.cardTwoFingerTap
            at(0.2) { one.touch(at: self.point(0.79, 0.44)); two.touch(at: self.point(0.88, 0.58)) }
            at(0.45) { one.tap(); two.tap() }
            at(0.7) {
                switch action {
                case .cycleOpacity: self.change { $0.cardDark = true }
                case .hideChat: self.change { $0.cardHidden = true }
                case .off: break
                }
            }
            at(1.0) { one.lift(); two.lift() }
            at(2.7) { self.change { $0 = self.initialScene(for: demo) } }
        case .edgeSwipe:
            at(0.2) { one.touch(at: self.point(0.99, 0.5)) }
            at(0.4) {
                one.move(to: self.point(0.76, 0.5), duration: 0.45)
                if on { self.change(duration: 0.5) { $0.cardHidden = false } }
            }
            at(1.0) { one.lift() }
            at(2.7) { self.change { $0.cardHidden = true } }
        case .handleDoubleTap:
            let action = gestures.handleDoubleTap
            at(0.25) { one.touch(at: self.point(self.handleShare, 0.5)) }
            at(0.5) { one.tap() }
            at(0.72) { one.tap() }
            at(0.95) {
                switch action {
                case .resetSize: self.change { $0.cardWidth = 0.3 }
                case .hideChat: self.change { $0.cardHidden = true }
                case .off: break
                }
            }
            at(1.2) { one.lift() }
            at(2.7) { self.change { $0 = self.initialScene(for: demo) } }
        case .handleSnaps:
            at(0.2) { one.touch(at: self.point(self.handleShare, 0.5)) }
            at(0.4) {
                one.move(to: self.point(0.58, 0.5), duration: 0.6)
                self.change(duration: 0.6) { $0.cardWidth = 0.4 }
            }
            at(1.0) {
                guard self.gestures.handleSnaps else { return }
                self.change(duration: 0.12) { $0.gripLit = true }
                self.at(0.25) { self.change(duration: 0.25) { $0.gripLit = false } }
            }
            at(1.25) { one.lift() }
            at(2.7) { self.change { $0.cardWidth = 0.3 } }
        case .handleDragToHide:
            at(0.2) { one.touch(at: self.point(self.handleShare, 0.5)) }
            at(0.4) {
                one.move(to: self.point(0.9, 0.5), duration: 0.7)
                self.change(duration: 0.7) {
                    $0.cardWidth = 0.1
                    $0.cardDim = on
                }
            }
            at(1.15) {
                one.lift()
                if on {
                    self.change(duration: 0.3) { $0.cardHidden = true; $0.cardDim = false }
                } else {
                    self.change { $0.cardWidth = 0.18 }
                }
            }
            at(2.6) {
                self.scene.cardWidth = 0.3
                self.layoutScene()
                self.change { $0 = self.initialScene(for: demo) }
            }
        case .handleOpacity:
            at(0.2) { one.touch(at: self.point(self.handleShare, 0.72)) }
            at(0.4) { one.move(to: self.point(self.handleShare, 0.24), duration: 1.0) }
            if on {
                for (index, shade) in [0.4, 0.5, 0.6, 0.7].enumerated() {
                    at(0.6 + Double(index) * 0.22) {
                        self.change(duration: 0.12) {
                            $0.cardShade = CGFloat(shade)
                            $0.gripLit = true
                        }
                        self.at(0.1) { self.change(duration: 0.1) { $0.gripLit = false } }
                    }
                }
            }
            at(1.55) { one.lift() }
            at(2.7) { self.change { $0 = self.initialScene(for: demo) } }
        case .handleHold:
            at(0.25) { one.touch(at: self.point(self.handleShare, 0.5)) }
            at(0.4) { one.press() }
            at(1.0) { self.change(duration: 0.35) { $0.menu = true } }
            at(1.2) { one.lift() }
            at(2.7) { self.change(duration: 0.25) { $0.menu = false } }
        case .chatTwoFingerTap:
            at(0.2) { one.touch(at: self.point(0.56, 0.74)); two.touch(at: self.point(0.66, 0.84)) }
            at(0.45) { one.tap(); two.tap() }
            at(0.75) { if on { self.change { $0.emotes = true } } }
            at(0.85) { one.lift(); two.lift() }
            at(2.7) { self.change { $0 = self.initialScene(for: demo) } }
        case .chatTwoFingerPull:
            at(0.2) { one.touch(at: self.point(0.56, 0.8)); two.touch(at: self.point(0.66, 0.88)) }
            at(0.45) {
                one.move(to: self.point(0.56, 0.62), duration: 0.6)
                two.move(to: self.point(0.66, 0.7), duration: 0.6)
                self.change(duration: 0.6) { $0.chatPull = 0.12 }
            }
            at(1.15) {
                one.lift()
                two.lift()
                self.change { $0.chatPull = 0; $0.emotes = on }
            }
            at(2.7) { self.change { $0 = self.initialScene(for: demo) } }
        }
    }

    /// Reduce Motion's still: fingertips where the gesture starts, and the screen as the gesture leaves it.
    private func holdStill(_ demo: GestureDemo) {
        let one = fingers[0]
        let two = fingers[1]
        let on = demo.isOn(gestures)
        switch demo {
        case .pictureDoubleTap:
            one.place(at: point(0.34, 0.5))
            if on { apply(gestures.pictureDoubleTap, to: &scene) }
        case .pictureTwoFingerTap:
            one.place(at: point(0.3, 0.44))
            two.place(at: point(0.4, 0.58))
            if on { apply(gestures.pictureTwoFingerTap, to: &scene) }
        case .pinchToZoom:
            one.place(at: point(0.16, 0.24))
            two.place(at: point(0.52, 0.78))
            scene.zoomed = on
        case .swipeBetweenLayouts:
            one.place(at: point(0.3, 0.36))
            two.place(at: point(0.3, 0.54))
            scene.band = on
        case .cardPinch:
            one.place(at: point(0.66, 0.36))
            two.place(at: point(0.92, 0.64))
            if on { scene.cardWidth = 0.42 }
        case .cardMove:
            one.place(at: point(0.12, 0.42))
            two.place(at: point(0.2, 0.56))
            scene.cardLeading = on
        case .cardTwoFingerTap:
            one.place(at: point(0.79, 0.44))
            two.place(at: point(0.88, 0.58))
            scene.cardDark = gestures.cardTwoFingerTap == .cycleOpacity
            scene.cardHidden = gestures.cardTwoFingerTap == .hideChat
        case .edgeSwipe:
            one.place(at: point(0.8, 0.5))
            scene.cardHidden = !on
        case .handleDoubleTap:
            one.place(at: point(handleShare, 0.5))
            if gestures.handleDoubleTap == .resetSize { scene.cardWidth = 0.3 }
            scene.cardHidden = gestures.handleDoubleTap == .hideChat
        case .handleSnaps:
            scene.cardWidth = 0.4
            scene.gripLit = gestures.handleSnaps
            one.place(at: point(handleShare, 0.5))
        case .handleDragToHide:
            scene.cardWidth = 0.12
            scene.cardDim = on
            one.place(at: point(handleShare, 0.5))
        case .handleOpacity:
            one.place(at: point(handleShare, 0.24))
            scene.cardShade = on ? 0.7 : 0.3
        case .handleHold:
            one.place(at: point(handleShare, 0.5))
            scene.menu = true
        case .chatTwoFingerTap:
            one.place(at: point(0.56, on ? 0.38 : 0.74))
            two.place(at: point(0.66, on ? 0.48 : 0.84))
            scene.emotes = on
        case .chatTwoFingerPull:
            one.place(at: point(0.56, on ? 0.3 : 0.62))
            two.place(at: point(0.66, on ? 0.38 : 0.7))
            scene.emotes = on
        }
        layoutScene()
    }
}

/// A fingertip on the demo's screen: a soft white disc that lands, taps with a ripple, slides and lifts.
@MainActor
final class FingerDotView: UIView {
    private static let side: CGFloat = 26
    private let ripple = CAShapeLayer()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        backgroundColor = UIColor.white.withAlphaComponent(0.82)
        layer.cornerRadius = Self.side / 2
        layer.borderWidth = 1.5
        layer.borderColor = UIColor.white.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)
        ripple.path = UIBezierPath(ovalIn: bounds).cgPath
        ripple.fillColor = UIColor.clear.cgColor
        ripple.strokeColor = UIColor.white.cgColor
        ripple.lineWidth = 2
        ripple.opacity = 0
        ripple.frame = bounds
        layer.addSublayer(ripple)
        isUserInteractionEnabled = false
        alpha = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func reset() {
        layer.removeAllAnimations()
        ripple.removeAllAnimations()
        alpha = 0
        transform = .identity
    }

    func place(at point: CGPoint) {
        center = point
        alpha = 1
        transform = .identity
    }

    func touch(at point: CGPoint) {
        center = point
        transform = CGAffineTransform(scaleX: 1.45, y: 1.45)
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
            self.alpha = 1
            self.transform = .identity
        }
    }

    func tap() {
        UIView.animate(withDuration: 0.08, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
            self.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        } completion: { _ in
            UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.transform = .identity
            }
        }
        spreadRipple(to: 2.4, duration: 0.45)
    }

    /// A press and hold: the disc sinks and a ring grows slowly around it until the menu opens.
    func press() {
        UIView.animate(withDuration: 0.5, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        }
        spreadRipple(to: 1.9, duration: 0.6)
    }

    func move(to point: CGPoint, duration: TimeInterval) {
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.center = point
        }
    }

    func lift() {
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
            self.alpha = 0
            self.transform = CGAffineTransform(scaleX: 1.3, y: 1.3)
        }
    }

    private func spreadRipple(to scale: CGFloat, duration: TimeInterval) {
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = scale
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.preferredFrameRateRange = MidgarFrameRate.motion.range()
        group.animations = [grow, fade]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ripple.add(group, forKey: "ripple")
    }
}
