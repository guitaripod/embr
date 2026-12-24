import UIKit
import Combine
import EmbrCore
import MidgarCommerce
import MidgarCore

/// One chat's style, over the chat it styles: the chat's own newest messages drawn in the style at the top, the
/// templates and every part by hand below, the chat behind the sheet changing with each tap. The text size and spacing
/// are everyone's; the looks are Founding Member's, and anyone can try them on here, wear one in one chat a day, or
/// keep the one on screen with a single purchase that keeps exactly it (D64).
final class ChatStyleViewController: UIViewController {
    private let entry: ChatsModel.Entry
    private let styles: ChatStyleStore
    private let preview: ChatStylePreview
    private let controls = ChatStyleControls()
    private let scrollView = UIScrollView()
    private let bar = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let buyButton = UIButton(configuration: .borderedProminent())
    private let wearButton = UIButton(configuration: .tinted())
    private let barNote = UILabel()
    private let moreButton = UIButton(configuration: .plain())
    private var draft: ChatStyle
    private var purchasing = false
    private var reportedOffer = false
    private var cancellables = Set<AnyCancellable>()

    init(entry: ChatsModel.Entry, messages: [ChatMessage], catalog: EmoteCatalog, styles: ChatStyleStore = .shared) {
        self.entry = entry
        self.styles = styles
        self.preview = ChatStylePreview(messages: messages, catalog: catalog)
        self.draft = styles.startingStyle(for: entry.id)
        super.init(nibName: nil, bundle: nil)
        title = entry.name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let began = ContinuousClock.now
        view.backgroundColor = Theme.background
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        buildLayout()
        buildBar()
        controls.onChange = { [weak self] style in self?.choose(style) }
        SupporterStore.shared.changes
            .merge(with: styles.changes.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        SupporterStore.shared.loadProduct()
        styles.tryOn(draft, for: entry.id)
        #if DEBUG
        poseForScreenshots()
        #endif
        render()
        rememberOpened()
        MidgarLog.info("chat style sheet open on \(entry.login): \(draft.template ?? (draft.hasLooks ? "custom" : "plain")), built in \(Self.milliseconds(since: began)) ms", category: .chat)
    }

    private static func milliseconds(since instant: ContinuousClock.Instant) -> Int {
        let elapsed = instant.duration(to: .now)
        return Int((Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15).rounded())
    }

    /// Set once the viewer has opened a style sheet, after which the Chats tab stops drawing the eye to its brush.
    static let openedKey = "chats.styles.sheetOpened"

    /// Notes that a sheet was opened, unless a screenshot posed it, which writes nothing on a device in real use.
    private func rememberOpened() {
        #if DEBUG
        guard ScreenshotRouter.option("Route") == nil else { return }
        #endif
        UserDefaults.standard.set(true, forKey: Self.openedKey)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || navigationController?.isBeingDismissed == true else { return }
        styles.tryOn(nil, for: entry.id)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let barHeight = bar.isHidden ? 0 : bar.bounds.height - view.safeAreaInsets.bottom
        if scrollView.contentInset.bottom != barHeight {
            scrollView.contentInset.bottom = barHeight
            scrollView.verticalScrollIndicatorInsets.bottom = barHeight
        }
    }

    private func buildLayout() {
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.setContentHuggingPriority(.required, for: .vertical)
        view.addSubview(preview)

        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.isLayoutMarginsRelativeArrangement = true
        controls.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 20, bottom: 32, trailing: 20)
        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(controls)
        view.addSubview(scrollView)

        let readable = view.readableContentGuide
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            preview.leadingAnchor.constraint(equalTo: readable.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: readable.trailingAnchor),
            preview.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.3),
            scrollView.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            controls.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            controls.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            controls.leadingAnchor.constraint(equalTo: readable.leadingAnchor, constant: -20),
            controls.trailingAnchor.constraint(equalTo: readable.trailingAnchor, constant: 20),
            scrollView.upAndDownOnly(),
        ])
    }

    /// The way to keep the look on screen, in reach while the viewer scrolls: the purchase, today's try, and what
    /// else the purchase holds.
    private func buildBar() {
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        buyButton.configuration?.cornerStyle = .large
        buyButton.configuration?.buttonSize = .large
        buyButton.addAction(UIAction { [weak self] _ in self?.buy() }, for: .primaryActionTriggered)
        wearButton.configuration?.cornerStyle = .large
        wearButton.configuration?.image = UIImage(systemName: "sparkles")
        wearButton.configuration?.imagePadding = 6
        wearButton.addAction(UIAction { [weak self] _ in self?.wearToday() }, for: .primaryActionTriggered)
        barNote.font = .preferredFont(forTextStyle: .caption1)
        barNote.adjustsFontForContentSizeCategory = true
        barNote.textColor = Theme.secondaryText
        barNote.textAlignment = .center
        barNote.numberOfLines = 0
        moreButton.configuration?.title = String(localized: "Everything in Founding Member")
        moreButton.configuration?.buttonSize = .small
        moreButton.addAction(UIAction { [weak self] _ in self?.presentFittingRoom() }, for: .primaryActionTriggered)

        let content = UIStackView(arrangedSubviews: [buyButton, wearButton, barNote, moreButton])
        content.axis = .vertical
        content.spacing = 8
        content.setCustomSpacing(4, after: barNote)
        content.translatesAutoresizingMaskIntoConstraints = false
        bar.contentView.addSubview(content)
        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        bar.contentView.addSubview(separator)
        let wide = content.widthAnchor.constraint(equalTo: bar.contentView.widthAnchor, constant: -40).aheadOfWords()
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            separator.topAnchor.constraint(equalTo: bar.topAnchor),
            separator.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)),
            content.topAnchor.constraint(equalTo: bar.contentView.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            content.centerXAnchor.constraint(equalTo: bar.contentView.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            wide,
        ])
    }

    private func choose(_ style: ChatStyle) {
        draft = style
        styles.save(style, for: entry.id)
        styles.tryOn(style, for: entry.id)
        render()
    }

    /// The accent the sheet's own controls wear: the style's, so the sheet looks like the chat it is dressing.
    private var tint: UIColor {
        guard let accent = draft.accent else { return Theme.accent }
        return accent.readable(on: ChatStyle.Ink(Theme.background, traits: traitCollection)).uiColor
    }

    private func render() {
        let member = SupporterStore.shared.isSupporter
        view.tintColor = tint
        navigationController?.view.tintColor = tint
        navigationItem.rightBarButtonItem?.tintColor = tint
        preview.show(draft)
        controls.show(draft)
        let offers = !member && draft.hasLooks
        if bar.isHidden == offers {
            bar.isHidden = !offers
            view.setNeedsLayout()
        }
        guard offers else { return }
        renderPurchase()
        renderTaste()
        reportOfferOnce()
    }

    private func renderPurchase() {
        let store = SupporterStore.shared
        let name = draft.title
        if let price = store.product?.displayPrice {
            buyButton.configuration?.title = draft.template == nil
                ? String(localized: "Keep This Style · \(price)")
                : String(localized: "Keep \(name) · \(price)")
            buyButton.isEnabled = !purchasing
        } else if store.productUnavailable {
            buyButton.configuration?.title = String(localized: "Try Again")
            buyButton.isEnabled = true
        } else {
            buyButton.configuration?.title = String(localized: "Loading Price…")
            buyButton.isEnabled = false
        }
        buyButton.configuration?.showsActivityIndicator = purchasing
        buyButton.tintColor = tint
        buyButton.configuration?.baseForegroundColor = ChatStyleControls.onColor(tint)
    }

    /// Today's try: a button while it is there, a note once it is worn or spent.
    private func renderTaste() {
        var note = String(localized: "Founding Member keeps every chat style, plus themes, app icons and a flame badge everyone in Embr sees. One purchase.")
        switch styles.taste {
        case .available:
            wearButton.isHidden = false
            wearButton.configuration?.title = String(localized: "Wear It Here Today")
        case .wearing(let channelID, let worn):
            wearButton.isHidden = true
            let wearing = channelID == entry.id
                ? String(localized: "You're wearing \(worn.title) in this chat until you leave Chats.")
                : String(localized: "You're wearing \(worn.title) in another chat until you leave Chats.")
            note = [wearing, note].sentences
        case .spent:
            wearButton.isHidden = true
            note = [String(localized: "You wore a style today. Your next try is tomorrow."), note].sentences
        case .member:
            wearButton.isHidden = true
        }
        barNote.text = SupporterStore.shared.productUnavailable && SupporterStore.shared.product == nil
            ? String(localized: "Purchases are not available right now.")
            : note
    }

    /// Sends `paywall.view` the first time a price for a look is in front of someone who can buy it.
    private func reportOfferOnce() {
        guard !reportedOffer, SupporterStore.shared.product != nil else { return }
        reportedOffer = true
        MidgarLog.info("chat style offer on screen: \(draft.template ?? "custom")", category: .supporter)
        MidgarPaywallMoments.noteShown(placement: .feature)
    }

    private func wearToday() {
        guard styles.wear(draft, on: entry.id) else { return }
        Haptics.notify(.success)
        dismiss(animated: true)
    }

    private func presentFittingRoom() {
        present(SupporterViewController.sheet(placement: .feature), animated: true)
    }

    private func buy() {
        guard !purchasing else { return }
        let store = SupporterStore.shared
        guard store.product != nil else {
            store.loadProduct()
            return
        }
        purchasing = true
        render()
        let kept = draft
        styles.keep(kept, onPurchaseFor: entry.id)
        Task { [weak self] in
            let outcome = await store.purchase(in: self?.view.window?.windowScene, tryingOn: nil)
            guard let self else { return }
            self.purchasing = false
            switch outcome {
            case .purchased:
                self.styles.keep(nil, onPurchaseFor: self.entry.id)
                self.styles.save(kept, for: self.entry.id)
                self.render()
                self.celebrate()
            case .pending:
                self.render()
                self.alert(String(localized: "Waiting for Approval"), String(localized: "The purchase finishes once it's approved."))
            case .cancelled:
                self.styles.keep(nil, onPurchaseFor: self.entry.id)
                self.render()
            case .failed(let message):
                self.styles.keep(nil, onPurchaseFor: self.entry.id)
                self.render()
                Haptics.notify(.error)
                self.alert(String(localized: "Purchase Failed"), message)
            }
        }
    }

    /// The style's own symbol bursts from the preview, once, as the purchase lands.
    private func celebrate() {
        Haptics.notify(.success)
        UIAccessibility.post(notification: .announcement, argument: SupporterCopy.bought(number: SupporterStore.shared.number))
        MidgarLog.info("chat style kept with the purchase: \(draft.template ?? "custom")", category: .supporter)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        ChatStyleBurst.play(over: preview, style: draft)
    }

    private func alert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    #if DEBUG
    /// `-screenshotStyleTemplate <id>` tries a template on and `-screenshotStyleScroll <points>` scrolls the controls.
    private func poseForScreenshots() {
        if let id = ScreenshotRouter.option("StyleTemplate"), let template = ChatStyle.template(id: id) {
            draft = draft.wearing(template)
            styles.tryOn(draft, for: entry.id)
        }
        if let offset = ScreenshotRouter.option("StyleScroll").flatMap(Double.init) {
            controls.buildAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let scrollView = self?.scrollView else { return }
                scrollView.setContentOffset(CGPoint(x: 0, y: offset - scrollView.adjustedContentInset.top), animated: false)
            }
        }
    }
    #endif
}

extension ChatStyleViewController {
    /// The sheet at its full height: the preview at its top is the chat in the style, with its own messages.
    static func sheet(for entry: ChatsModel.Entry, messages: [ChatMessage], catalog: EmoteCatalog, from host: UIViewController) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: ChatStyleViewController(entry: entry, messages: messages, catalog: catalog))
        SheetShape.prepare(navigation, from: host)
        navigation.sheetPresentationController?.detents = [.large()]
        return navigation
    }
}

/// A short burst of the style's pattern symbol, the purchase's moment.
@MainActor
enum ChatStyleBurst {
    static func play(over view: UIView, style: ChatStyle) {
        let symbol = ChatPattern.symbol(style.pattern) ?? "sparkle"
        let color = (style.accent ?? ChatStyle.Ink(0x9146FF)).uiColor
        guard let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold))?
            .withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        let renderer = UIGraphicsImageRenderer(size: image.size)
        let drawn = renderer.image { _ in image.draw(at: .zero) }
        let emitter = CAEmitterLayer()
        emitter.emitterPosition = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        emitter.emitterShape = .point
        let cell = CAEmitterCell()
        cell.contents = drawn.cgImage
        cell.birthRate = 60
        cell.lifetime = 1.1
        cell.velocity = 180
        cell.velocityRange = 80
        cell.emissionRange = .pi * 2
        cell.spin = 2
        cell.spinRange = 4
        cell.scale = 0.9
        cell.scaleRange = 0.4
        cell.scaleSpeed = -0.5
        cell.alphaSpeed = -0.9
        emitter.emitterCells = [cell]
        view.superview?.layer.addSublayer(emitter)
        emitter.frame = view.frame
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { emitter.birthRate = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { emitter.removeFromSuperlayer() }
    }
}
