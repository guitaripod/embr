import Combine
import EmbrCore
import MidgarCore
import UIKit

/// How subtitles look: their size and place, which are everyone's, and the looks a Founding Member keeps. Opened over a
/// stream, the subtitles on the picture beside it wear whatever is chosen here; from Settings a picture of its own shows
/// it. Anyone can try any look on, wear one for one stream a day, or keep the one on screen with the purchase (D73).
final class SubtitleLookViewController: UIViewController {
    private let looks: SubtitleLookStore
    private let store: SettingsStore
    private weak var subtitles: SubtitleController?
    private let isOverStream: Bool
    private lazy var preview = SubtitleLookPreview()
    private let controls = SubtitleLookControls()
    private let scrollView = UIScrollView()
    private lazy var bar = LookOfferBar(host: self)
    private var draft: SubtitleLook
    private var cancellables = Set<AnyCancellable>()

    /// - Parameter subtitles: the subtitles on the picture beside it, on whose player today's look is worn at once; nil
    ///   from Settings, from where it is worn on the next stream.
    init(subtitles: SubtitleController?, looks: SubtitleLookStore = .shared, store: SettingsStore = .shared) {
        self.looks = looks
        self.store = store
        self.subtitles = subtitles
        self.isOverStream = subtitles != nil
        self.draft = looks.startingLook
        super.init(nibName: nil, bundle: nil)
        title = SubtitleCopy.styleAndSize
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
        layOut()
        controls.onChange = { [weak self] look in self?.choose(look) }
        controls.onScale = { [weak self] scale in self?.change { $0.scale = scale == 1 ? nil : scale } }
        controls.onPlace = { [weak self] atTop in self?.change { $0.atTop = atTop ? true : nil } }
        bar.onKeep = { [weak self] keeps in self?.looks.keep(onPurchase: keeps ? self?.draft : nil) }
        bar.onBought = { [weak self] in self?.bought() }
        bar.onWear = { [weak self] in self?.wearToday() }
        SupporterStore.shared.changes
            .merge(with: looks.changes, store.changes.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        SupporterStore.shared.loadProduct()
        #if DEBUG
        poseForScreenshots()
        #endif
        render()
        let elapsed = began.duration(to: .now).components
        MidgarLog.info("subtitle look sheet open: \(draft.logName), built in \(Int(Double(elapsed.attoseconds) / 1e15)) ms", category: .listening)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        looks.tryOn(draft)
        subtitles?.setDressing(true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        looks.tryOn(nil)
        subtitles?.setDressing(false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let covered = bar.isHidden ? 0 : bar.bounds.height - view.safeAreaInsets.bottom
        guard scrollView.contentInset.bottom != covered else { return }
        scrollView.contentInset.bottom = covered
        scrollView.verticalScrollIndicatorInsets.bottom = covered
    }

    private func layOut() {
        controls.isLayoutMarginsRelativeArrangement = true
        controls.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 20, bottom: 32, trailing: 20)
        scrollView.alwaysBounceVertical = true
        scrollView.addSubview(controls)
        for part in [scrollView, bar] { view.addSubview(part) }
        for part in [scrollView, controls, bar] { part.translatesAutoresizingMaskIntoConstraints = false }
        let readable = view.readableContentGuide
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: isOverStream ? view.topAnchor : addPreview().bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            controls.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            controls.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            controls.leadingAnchor.constraint(equalTo: readable.leadingAnchor, constant: -20),
            controls.trailingAnchor.constraint(equalTo: readable.trailingAnchor, constant: 20),
            scrollView.upAndDownOnly(),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func addPreview() -> UIView {
        preview.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            preview.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
        ])
        return preview
    }

    private func choose(_ look: SubtitleLook) {
        draft = look
        looks.save(look)
        looks.tryOn(look)
        render()
    }

    private func change(_ edit: (inout SubtitlePreferences) -> Void) {
        var preferences = store.current.subtitlePreferences
        edit(&preferences)
        store.update { $0.subtitles = preferences }
    }

    private func render() {
        let preferences = store.current.subtitlePreferences, atTop = preferences.atTop == true
        if !isOverStream { preview.show(draft, scale: preferences.textScale, atTop: atTop) }
        controls.show(draft, scale: preferences.textScale, atTop: atTop)
        let isMember = SupporterStore.shared.isSupporter
        controls.setFootnote(isMember ? nil : String(localized: "Text size and position are free for everyone. Founding Member keeps your subtitle look, plus chat styles, themes, app icons and a flame badge everyone in Embr sees. One purchase."))
        bar.show(isMember || draft.isStandard ? nil : offer, tint: Theme.accent)
    }

    private var offer: LookOfferBar.Offer {
        let title = draft.title, isPreset = draft.template != nil
        var wear: String?, news: String?
        switch looks.taste {
        case .available: wear = isOverStream ? String(localized: "Wear It on This Stream") : String(localized: "Wear It on Your Next Stream")
        case .ready(let look): news = String(localized: "\(look.title) goes on the next stream you open.")
        case .wearing(let look): news = String(localized: "You're wearing \(look.title) on this stream.")
        case .spent: news = String(localized: "You wore a subtitle look today. Your next try is tomorrow.")
        case .member: break
        }
        return LookOfferBar.Offer(
            keep: { isPreset ? String(localized: "Keep \(title) · \($0)") : String(localized: "Keep This Look · \($0)") },
            wear: wear, news: news
        )
    }

    private func wearToday() {
        guard looks.wear(draft, on: subtitles?.page) else { return }
        Haptics.notify(.success)
        dismiss(animated: true)
    }

    private func bought() {
        looks.save(draft)
        MidgarLog.info("subtitle look kept with the purchase: \(draft.logName)", category: .supporter)
        render()
    }

    #if DEBUG
    /// `SHOT_SUBTITLELOOK=<preset>` tries a preset on and `SHOT_LOOKSCROLL=<points>` scrolls the controls.
    private func poseForScreenshots() {
        if let id = ScreenshotRouter.option("SubtitleLook"), let look = SubtitleLook.template(id: id) { draft = look }
        guard let offset = ScreenshotRouter.option("LookScroll").flatMap(Double.init) else { return }
        controls.buildAll()
        ScreenshotRouter.after(0.8) { [weak self] in
            guard let scrollView = self?.scrollView else { return }
            scrollView.setContentOffset(CGPoint(x: 0, y: offset - scrollView.adjustedContentInset.top), animated: false)
        }
    }
    #endif
}

extension SubtitleLookViewController {
    /// The sheet as Settings opens it.
    static func sheet(from host: UIViewController) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: SubtitleLookViewController(subtitles: nil))
        SheetShape.prepare(navigation, from: host)
        navigation.sheetPresentationController?.detents = [.large()]
        return navigation
    }
}
