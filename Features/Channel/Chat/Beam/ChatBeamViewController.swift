import UIKit
import Combine
import EmbrCore
import MidgarCommerce
import MidgarCore

/// The chat beam, made one's own: the chat's newest messages over the beam at the top, flaring as a chat would, and
/// every part of it below. Turning it off is everyone's; the rest is Founding Member's, and anyone can try any beam on
/// here, wear it for one stream a day, or keep the one on screen with the purchase (D68).
final class ChatBeamViewController: UIViewController {
    private let store: ChatBeamStore
    private weak var visit: AnyObject?
    private let preview: ChatBeamPreview
    private let controls = ChatBeamControls()
    private let scrollView = UIScrollView()
    private let bar = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let buyButton = UIButton(configuration: .borderedProminent())
    private let wearButton = UIButton(configuration: .tinted())
    private let barNote = UILabel()
    private let moreButton = UIButton(configuration: .plain())
    private var draft: ChatBeam
    private var purchasing = false
    private var reportedOffer = false
    private var cancellables = Set<AnyCancellable>()

    /// - Parameter visit: the channel page the sheet was opened from, where today's beam is worn at once; from
    ///   Settings it is worn on the next stream instead.
    init(visit: AnyObject?, messages: [ChatMessage], catalog: EmoteCatalog, store: ChatBeamStore = .shared) {
        self.store = store
        self.visit = visit
        self.preview = ChatBeamPreview(messages: messages, catalog: catalog)
        self.draft = store.startingBeam
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Chat Beam")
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
        controls.onChange = { [weak self] beam in self?.choose(beam) }
        controls.onEnabledChange = { [weak self] on in self?.setEnabled(on) }
        SupporterStore.shared.changes
            .merge(with: store.changes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        SupporterStore.shared.loadProduct()
        #if DEBUG
        poseForScreenshots()
        #endif
        render()
        let elapsed = began.duration(to: .now)
        let ms = Int(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
        MidgarLog.info("chat beam sheet open: \(draft.title), built in \(ms) ms", category: .chat)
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
            preview.heightAnchor.constraint(equalToConstant: ChatBeamPreview.height),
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

    /// The way to keep the beam on screen, in reach while the viewer scrolls: the purchase, today's try, and what else
    /// the purchase holds.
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

    private func choose(_ beam: ChatBeam) {
        draft = beam
        store.save(beam)
        render()
    }

    private func setEnabled(_ on: Bool) {
        SettingsStore.shared.update { $0.chatBeam = on ? nil : false }
        MidgarLog.info("chat beam turned \(on ? "on" : "off")", category: .chat)
        render()
    }

    /// The accent the sheet's own controls wear: the beam's body color, so the sheet looks like the beam it dresses.
    private var tint: UIColor {
        guard !draft.followsAccent else { return Theme.accent }
        let body = draft.shaderColors(accent: ChatStyle.Ink(Theme.accent))[1]
        return body.readable(on: ChatStyle.Ink(Theme.background, traits: traitCollection)).uiColor
    }

    private func render() {
        let member = SupporterStore.shared.isSupporter
        view.tintColor = tint
        navigationController?.view.tintColor = tint
        preview.show(draft)
        controls.show(draft, enabled: store.isEnabled)
        let offers = !member && !draft.isStandard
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
        if let price = store.product?.displayPrice {
            buyButton.configuration?.title = draft.template == nil
                ? String(localized: "Keep This Beam · \(price)")
                : String(localized: "Keep \(draft.title) · \(price)")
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

    /// Today's try: a button while it is there, a note once it is picked, worn or spent.
    private func renderTaste() {
        var note = String(localized: "Founding Member keeps your chat beam, plus chat styles, themes, app icons and a flame badge everyone in Embr sees. One purchase.")
        switch store.taste {
        case .available:
            wearButton.isHidden = false
            wearButton.configuration?.title = visit == nil
                ? String(localized: "Wear It on Your Next Stream")
                : String(localized: "Wear It on This Stream")
        case .ready(let beam):
            wearButton.isHidden = true
            note = [String(localized: "\(beam.title) goes on the next stream you open."), note].sentences
        case .wearing(let beam):
            wearButton.isHidden = true
            note = [String(localized: "You're wearing \(beam.title) on this stream."), note].sentences
        case .spent:
            wearButton.isHidden = true
            note = [String(localized: "You wore a beam today. Your next try is tomorrow."), note].sentences
        case .member:
            wearButton.isHidden = true
        }
        barNote.text = SupporterStore.shared.productUnavailable && SupporterStore.shared.product == nil
            ? String(localized: "Purchases are not available right now.")
            : note
    }

    /// Sends `paywall.view` the first time a price for a beam is in front of someone who can buy it.
    private func reportOfferOnce() {
        guard !reportedOffer, SupporterStore.shared.product != nil else { return }
        reportedOffer = true
        MidgarLog.info("chat beam offer on screen: \(draft.template ?? "custom")", category: .supporter)
        MidgarPaywallMoments.noteShown(placement: .feature)
    }

    private func wearToday() {
        if !store.isEnabled { setEnabled(true) }
        guard store.wear(draft, on: visit) else { return }
        Haptics.notify(.success)
        dismiss(animated: true)
    }

    private func presentFittingRoom() {
        let sheet = SupporterViewController.sheet(placement: .feature)
        SheetShape.keepUnderHiddenBar(sheet, over: self)
        present(sheet, animated: true)
    }

    private func buy() {
        guard !purchasing else { return }
        let supporter = SupporterStore.shared
        guard supporter.product != nil else {
            supporter.loadProduct()
            return
        }
        purchasing = true
        render()
        let kept = draft
        store.keep(onPurchase: kept)
        Task { [weak self] in
            let outcome = await supporter.purchase(in: self?.view.window?.windowScene, tryingOn: nil)
            guard let self else { return }
            self.purchasing = false
            switch outcome {
            case .purchased:
                self.store.keep(onPurchase: nil)
                self.store.save(kept)
                if !self.store.isEnabled { self.setEnabled(true) }
                self.render()
                self.celebrate()
            case .pending:
                self.render()
                self.alert(String(localized: "Waiting for Approval"), String(localized: "The purchase finishes once it's approved."))
            case .cancelled:
                self.store.keep(onPurchase: nil)
                self.render()
            case .failed(let message):
                self.store.keep(onPurchase: nil)
                self.render()
                Haptics.notify(.error)
                self.alert(String(localized: "Purchase Failed"), message)
            }
        }
    }

    /// The beam surges end to end as the purchase lands.
    private func celebrate() {
        Haptics.notify(.success)
        UIAccessibility.post(notification: .announcement, argument: SupporterCopy.bought(number: SupporterStore.shared.number))
        MidgarLog.info("chat beam kept with the purchase: \(draft.template ?? "custom")", category: .supporter)
        preview.surge()
    }

    private func alert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    #if DEBUG
    /// `SHOT_BEAMTEMPLATE=<id>` tries a preset on and `SHOT_BEAMSCROLL=<points>` scrolls the controls.
    private func poseForScreenshots() {
        if let id = ScreenshotRouter.option("BeamTemplate"), let template = ChatBeam.template(id: id) {
            draft = template
        }
        if let offset = ScreenshotRouter.option("BeamScroll").flatMap(Double.init) {
            controls.buildAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let scrollView = self?.scrollView else { return }
                scrollView.setContentOffset(CGPoint(x: 0, y: offset - scrollView.adjustedContentInset.top), animated: false)
            }
        }
    }
    #endif
}

extension ChatBeamViewController {
    /// The sheet at its full height, over the stream or Settings it was opened from.
    static func sheet(visit: AnyObject?, messages: [ChatMessage], catalog: EmoteCatalog, from host: UIViewController) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: ChatBeamViewController(visit: visit, messages: messages, catalog: catalog))
        SheetShape.prepare(navigation, from: host)
        navigation.sheetPresentationController?.detents = [.large()]
        return navigation
    }
}
