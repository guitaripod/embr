import UIKit
import Combine
import EmbrCore
import MidgarCommerce
import MidgarCore
import MidgarStage

/// Founding Member on iPhone and iPad. Before the purchase it is a fitting room: every look can be tried on, shown
/// on this screen and in a chat preview drawn by the real chat, and the purchase keeps exactly what was tried on. For a
/// member the same controls change the app at once, with their founding number and the state of their badge.
final class SupporterViewController: UIViewController {
    /// Where a look picked for a taste is worn: the viewer's chat on the next stream, or Embr Studio's activity page
    /// behind the sheet.
    enum TasteSurface {
        case chat
        case activity
    }

    private let placement: MidgarSignal.Placement
    private let tasteSurface: TasteSurface
    private var hasReportedShown = false
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let flame = MidgarHeroView(label: "Supporter hero", look: SupporterHeroStage.look(for: SupporterLookChoice.tryOn.badgeColor))
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let preview = SupporterChatPreview()
    private let controls = SupporterLookControls()
    private let badgeLabel = UILabel()
    private let badgeRetry = UIButton(configuration: .plain())
    private let buyBar = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let buyButton = UIButton(configuration: .borderedProminent())
    private let buyNote = UILabel()
    private let restoreButton = UIButton(configuration: .plain())
    private var cancellables = Set<AnyCancellable>()
    private var purchasing = false
    private var draft = SupporterLookChoice.tryOn
    private let tasteRow = UIStackView()
    private let tasteButton = UIButton(configuration: .tinted())
    private let tasteNote = UILabel()
    private var signedIn = false

    /// The stage's height: the flame at the size it always had, with room for its light.
    private static let heroHeight: CGFloat = 146

    /// - Parameter placement: Where the page was opened from, as `paywall.view` reports it: `settings` for its own
    ///   row, `feature` for Hyper Low Latency, `moment` for the offer after a watched stream.
    init(placement: MidgarSignal.Placement, tasteSurface: TasteSurface = .chat) {
        self.placement = placement
        self.tasteSurface = tasteSurface
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let began = ContinuousClock.now
        title = SupporterCopy.name(number: nil)
        view.backgroundColor = Theme.background
        draft.icon = SupporterStore.currentIcon
        if let worn = LookTasteStore.shared.worn { draft = worn }
        buildLayout()
        buildBuyBar()
        controls.onChange = { [weak self] choice in self?.choose(choice) }
        SupporterStore.shared.changes
            .merge(with: LookTasteStore.shared.changes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.render() }
            .store(in: &cancellables)
        SupporterStore.shared.loadProduct()
        readSignIn()
        #if DEBUG
        poseForScreenshots()
        #endif
        render()
        MidgarLog.info("fitting room built in \(Self.milliseconds(since: began)) ms, from \(placement.rawValue)", category: .supporter)
    }

    private static func milliseconds(since instant: ContinuousClock.Instant) -> Int {
        let elapsed = instant.duration(to: .now)
        return Int((Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15).rounded())
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reportShownOnce()
    }

    /// Sends `paywall.view` with where the page was opened from, once per page and only for someone who can still
    /// buy: for a member this page is where they change their looks, and a page pushed over it and popped again is not
    /// a second view.
    private func reportShownOnce() {
        guard !hasReportedShown, !SupporterStore.shared.isSupporter else { return }
        hasReportedShown = true
        MidgarLog.info("fitting room on screen, from \(placement.rawValue)", category: .supporter)
        MidgarPaywallMoments.noteShown(placement: placement)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let barHeight = buyBar.isHidden ? 0 : buyBar.bounds.height - view.safeAreaInsets.bottom
        if scrollView.contentInset.bottom != barHeight {
            scrollView.contentInset.bottom = barHeight
            scrollView.verticalScrollIndicatorInsets.bottom = barHeight
        }
    }

    private func buildLayout() {
        scrollView.alwaysBounceVertical = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 16
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 20, leading: 20, bottom: 32, trailing: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        flame.heightAnchor.constraint(equalToConstant: Self.heroHeight).isActive = true
        flame.accessibilityIgnoresInvertColors = true

        titleLabel.font = .preferredFont(forTextStyle: .title1).bold
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header

        bodyLabel.font = .preferredFont(forTextStyle: .body)
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textColor = Theme.secondaryText
        bodyLabel.textAlignment = .center
        bodyLabel.numberOfLines = 0

        badgeLabel.font = .preferredFont(forTextStyle: .footnote)
        badgeLabel.adjustsFontForContentSizeCategory = true
        badgeLabel.textColor = Theme.secondaryText
        badgeLabel.numberOfLines = 0
        badgeLabel.textAlignment = .center
        badgeRetry.configuration?.title = String(localized: "Try Again")
        badgeRetry.addAction(UIAction { _ in SupporterStore.shared.retryBadge() }, for: .primaryActionTriggered)

        restoreButton.configuration?.title = String(localized: "Restore Purchase")
        restoreButton.addAction(UIAction { [weak self] _ in self?.restore() }, for: .primaryActionTriggered)

        let hyper = makeHyperPerk()
        buildTasteRow()
        [flame, titleLabel, bodyLabel, hyper, preview, tasteRow, badgeLabel, badgeRetry, controls, restoreButton].forEach(stack.addArrangedSubview)
        stack.setCustomSpacing(4, after: flame)
        stack.setCustomSpacing(8, after: titleLabel)
        stack.setCustomSpacing(18, after: bodyLabel)
        stack.setCustomSpacing(22, after: hyper)
        stack.setCustomSpacing(10, after: preview)
        stack.setCustomSpacing(16, after: tasteRow)
        stack.setCustomSpacing(28, after: badgeRetry)
        stack.setCustomSpacing(28, after: controls)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: scrollView.frameLayoutGuide.widthAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 600),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor).withPriority(.defaultHigh),
            scrollView.upAndDownOnly(),
        ])
    }

    /// Hyper Low Latency, the perk that comes with Founding Member besides the looks; tapping it opens what it does.
    private func makeHyperPerk() -> UIView {
        let title = UILabel()
        title.text = String(localized: "Hyper Low Latency")
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = Theme.primaryText
        title.numberOfLines = 0

        let badge = ExperimentalBadge(style: .experimental)
        badge.isUserInteractionEnabled = false

        let detail = UILabel()
        detail.text = String(localized: "Live streams as little as 3 seconds behind the streamer instead of about 10.").holdingNumbers
        detail.font = .preferredFont(forTextStyle: .subheadline)
        detail.adjustsFontForContentSizeCategory = true
        detail.textColor = Theme.secondaryText
        detail.numberOfLines = 0

        let bolt = UIImageView(image: UIImage(systemName: "bolt.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold)))
        bolt.tintColor = ExperimentalBadge.colors[0]
        bolt.contentMode = .center
        bolt.keepOwnWidth()

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)))
        chevron.tintColor = Theme.secondaryText
        chevron.keepOwnWidth()

        let text = UIStackView(arrangedSubviews: [title, badge, detail])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = 5

        let row = UIStackView(arrangedSubviews: [bolt, text, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 14
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false

        let card = UIControl()
        card.backgroundColor = Theme.surface
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
        ])
        card.isAccessibilityElement = true
        card.accessibilityTraits = .button
        card.accessibilityLabel = "\(String(localized: "Hyper Low Latency")), \(String(localized: "Experimental")). \(detail.text ?? "")"
        card.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let info = HyperLatencyInfoViewController()
            SheetShape.prepare(info, from: self)
            self.present(info, animated: true)
        }, for: .touchUpInside)
        return card
    }

    /// The purchase stays in reach while someone scrolls through the looks.
    private func buildBuyBar() {
        buyBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(buyBar)

        buyButton.configuration?.cornerStyle = .large
        buyButton.configuration?.buttonSize = .large
        buyButton.addAction(UIAction { [weak self] _ in self?.buy() }, for: .primaryActionTriggered)

        buyNote.font = .preferredFont(forTextStyle: .caption1)
        buyNote.adjustsFontForContentSizeCategory = true
        buyNote.textColor = Theme.secondaryText
        buyNote.textAlignment = .center
        buyNote.numberOfLines = 0

        let content = UIStackView(arrangedSubviews: [buyButton, buyNote])
        content.axis = .vertical
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        buyBar.contentView.addSubview(content)
        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        buyBar.contentView.addSubview(separator)

        NSLayoutConstraint.activate([
            buyBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            buyBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            buyBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            separator.topAnchor.constraint(equalTo: buyBar.topAnchor),
            separator.leadingAnchor.constraint(equalTo: buyBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: buyBar.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)),
            content.topAnchor.constraint(equalTo: buyBar.contentView.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            content.centerXAnchor.constraint(equalTo: buyBar.contentView.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            content.widthAnchor.constraint(equalTo: buyBar.contentView.widthAnchor, constant: -40).withPriority(.defaultHigh),
        ])
    }

    /// The looks on screen: the member's own, or what is being tried on.
    private var shown: SupporterLookChoice {
        SupporterStore.shared.isSupporter ? SupporterStore.shared.choice : draft
    }

    private func choose(_ choice: SupporterLookChoice) {
        flame.pulse()
        let store = SupporterStore.shared
        guard store.isSupporter else {
            draft = choice
            render()
            return
        }
        let current = store.choice
        if choice.theme != current.theme { store.setTheme(choice.theme) }
        if choice.accent != current.accent { store.setAccent(choice.accent) }
        if choice.chatFont != current.chatFont { store.setChatFont(choice.chatFont) }
        if choice.badgeColor != current.badgeColor || choice.nameStyle != current.nameStyle {
            store.setBadgeStyle(color: choice.badgeColor, nameStyle: choice.nameStyle)
        }
        if choice.icon != current.icon {
            SupporterStore.setIcon(choice.icon)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.render() }
        }
        render()
    }

    private func render() {
        let store = SupporterStore.shared
        let supporter = store.isSupporter
        let look = shown

        if supporter {
            traitOverrides.remove(SupporterThemeTrait.self)
            view.tintColor = nil
        } else {
            traitOverrides[SupporterThemeTrait.self] = look.theme
            view.tintColor = look.accent.color
        }

        flame.look = SupporterHeroStage.look(for: look.badgeColor)
        flame.show(SupporterHeroStage.card(for: look.badgeColor))
        if supporter {
            titleLabel.text = SupporterCopy.name(number: store.number)
            bodyLabel.text = SupporterCopy.ownerBody
        } else {
            titleLabel.text = SupporterCopy.invitation
            bodyLabel.text = SupporterCopy.invitationBody
        }
        preview.show(look, number: supporter ? store.number : nil)
        renderTaste()
        controls.show(look)

        badgeLabel.text = badgeText(store)
        badgeLabel.isHidden = badgeLabel.text == nil
        badgeRetry.isHidden = store.badge != .failed

        buyBar.isHidden = supporter
        restoreButton.isHidden = supporter
        if let price = store.product?.displayPrice {
            buyButton.configuration?.title = String(localized: "Unlock the Looks · \(price)")
            buyButton.isEnabled = !purchasing
        } else if store.productUnavailable {
            buyButton.configuration?.title = String(localized: "Try Again")
            buyButton.isEnabled = true
        } else {
            buyButton.configuration?.title = String(localized: "Loading Price…")
            buyButton.isEnabled = false
        }
        buyButton.configuration?.showsActivityIndicator = purchasing
        buyButton.tintColor = look.accent.color
        buyButton.configuration?.baseForegroundColor = look.accent.prefersDarkText ? .black : .white
        buyNote.text = buyNoteText(store)
        view.setNeedsLayout()
    }

    /// Wearing the look being tried on in the viewer's own chat for one stream (D60): a button and what it does, or
    /// where the day's try stands.
    private func buildTasteRow() {
        tasteRow.axis = .vertical
        tasteRow.alignment = .center
        tasteRow.spacing = 6
        tasteButton.configuration?.image = UIImage(systemName: "bubble.left.and.text.bubble.right.fill")
        tasteButton.configuration?.imagePadding = 6
        tasteButton.configuration?.cornerStyle = .capsule
        tasteButton.configuration?.title = String(localized: "Wear It in My Chat")
        tasteButton.addAction(UIAction { [weak self] _ in self?.wearInChat() }, for: .primaryActionTriggered)
        tasteNote.font = .preferredFont(forTextStyle: .footnote)
        tasteNote.adjustsFontForContentSizeCategory = true
        tasteNote.textColor = Theme.secondaryText
        tasteNote.textAlignment = .center
        tasteNote.numberOfLines = 0
        [tasteButton, tasteNote].forEach(tasteRow.addArrangedSubview)
        tasteRow.isHidden = true
    }

    /// Whether a Twitch account is signed in, since the look is worn on the viewer's own messages.
    private func readSignIn() {
        Task { [weak self] in
            let user = await AuthService.shared.currentUser()
            guard let self else { return }
            self.signedIn = user != nil
            self.renderTaste()
        }
    }

    private func renderTaste() {
        let state = LookTasteStore.shared.state
        let note: String?
        var offersButton = false
        let onActivity = tasteSurface == .activity
        switch state {
        case .member:
            note = nil
        case .available:
            offersButton = signedIn || onActivity
            note = !offersButton ? nil : onActivity
                ? String(localized: "Try this look on your activity page once a day. Only you see it, until you leave the page.", comment: "Fitting room, a taste offered from Embr Studio's activity page")
                : String(localized: "Try this look in your own chat for one stream a day. Only you see it, until you leave the stream.")
        case .ready:
            offersButton = true
            note = onActivity
                ? String(localized: "Close this to see it on your activity page.", comment: "Fitting room, a taste picked from Embr Studio's activity page")
                : String(localized: "Ready for the next stream you open. Pick another look to wear that one instead.")
        case .wearing:
            note = onActivity
                ? String(localized: "You're wearing a look on this page. It folds back when you leave.", comment: "Fitting room, a taste worn on Embr Studio's activity page")
                : String(localized: "You're wearing a look in this stream's chat. It folds back when you leave.")
        case .spent:
            note = onActivity
                ? String(localized: "Tried today. Your next try is tomorrow.", comment: "Fitting room, the day's taste is used, from Embr Studio's activity page")
                : String(localized: "Tried in your chat today. Your next try is tomorrow.")
        }
        tasteButton.isHidden = !offersButton
        if case .ready(let chosen) = state, chosen == draft {
            tasteButton.configuration?.title = String(localized: "Wearing It Next")
            tasteButton.configuration?.image = UIImage(systemName: "checkmark")
            tasteButton.isEnabled = false
        } else {
            tasteButton.configuration?.title = onActivity
                ? String(localized: "Wear It on My Activity", comment: "Fitting room button, wears the look on Embr Studio's activity page")
                : String(localized: "Wear It in My Chat")
            tasteButton.configuration?.image = UIImage(systemName: onActivity ? "paintbrush.pointed.fill" : "bubble.left.and.text.bubble.right.fill")
            tasteButton.isEnabled = true
        }
        tasteNote.text = note
        tasteNote.isHidden = note == nil
        tasteRow.isHidden = note == nil && !offersButton
    }

    /// Keeps the look on screen for the viewer's next stream, or the one behind this sheet, and goes back to it.
    private func wearInChat() {
        Haptics.selection()
        LookTasteStore.shared.choose(draft)
        guard presentingViewController != nil, navigationController?.viewControllers.first === self else { return }
        dismiss(animated: true)
    }

    private func buyNoteText(_ store: SupporterStore) -> String {
        if store.productUnavailable && store.product == nil {
            return String(localized: "Purchases are not available right now.")
        }
        return SupporterCopy.purchaseNote(count: store.supporterCount)
    }

    private func badgeText(_ store: SupporterStore) -> String? {
        guard store.isSupporter else { return nil }
        switch store.badge {
        case .needsSignIn: return String(localized: "Log in with Twitch in Settings to show your badge in chat.")
        case .shown(let login): return String(localized: "Your badge shows beside \(login) in chat.")
        case .failed: return String(localized: "Your badge couldn't be turned on yet.")
        case .claiming: return String(localized: "Turning on your badge…")
        case .none: return nil
        }
    }

    private func buy() {
        guard !purchasing else { return }
        guard SupporterStore.shared.product != nil else {
            SupporterStore.shared.loadProduct()
            return
        }
        purchasing = true
        render()
        let tried = draft
        Task { [weak self] in
            let outcome = await SupporterStore.shared.purchase(in: self?.view.window?.windowScene, tryingOn: tried)
            guard let self else { return }
            self.purchasing = false
            switch outcome {
            case .purchased:
                self.render()
                self.celebrate()
            case .pending:
                self.render()
                self.alert(String(localized: "Waiting for Approval"), String(localized: "The purchase finishes once it's approved."))
            case .cancelled:
                self.render()
            case .failed(let message):
                self.render()
                Haptics.notify(.error)
                self.alert(String(localized: "Purchase Failed"), message)
            }
        }
    }

    /// Brings the flame into view, then lets its stage celebrate in the member's color.
    private func celebrate() {
        Haptics.notify(.success)
        UIAccessibility.post(notification: .announcement, argument: SupporterCopy.bought(number: SupporterStore.shared.number))
        let top = CGPoint(x: 0, y: -scrollView.adjustedContentInset.top)
        let play = { [weak self] in
            guard let self else { return }
            self.flame.celebrate()
        }
        guard !UIAccessibility.isReduceMotionEnabled else {
            scrollView.setContentOffset(top, animated: false)
            play()
            return
        }
        UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState], animations: {
            self.scrollView.contentOffset = top
        }, completion: { _ in play() })
    }

    #if DEBUG
    /// Tries a look on and scrolls for a screenshot: `-screenshotLook theme,flame,nameStyle,font,accent` and
    /// `-screenshotScroll <points>`.
    private func poseForScreenshots() {
        if let look = ScreenshotRouter.option("Look")?.split(separator: ",").map(String.init), look.count == 5 {
            draft.theme = SupporterTheme(rawValue: look[0]) ?? draft.theme
            draft.badgeColor = SupporterAccent(rawValue: look[1]) ?? draft.badgeColor
            draft.nameStyle = SupporterAPI.NameStyle(rawValue: look[2]) ?? draft.nameStyle
            draft.chatFont = SupporterChatFont(rawValue: look[3]) ?? draft.chatFont
            draft.accent = SupporterAccent(rawValue: look[4]) ?? draft.accent
        }
        if let offset = ScreenshotRouter.option("Scroll").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let scrollView = self?.scrollView else { return }
                scrollView.setContentOffset(CGPoint(x: 0, y: offset - scrollView.adjustedContentInset.top), animated: false)
            }
        }
    }
    #endif

    private func restore() {
        Task { [weak self] in
            if !(await SupporterStore.shared.restore()) {
                self?.alert(String(localized: "Nothing to Restore"), SupporterCopy.nothingToRestore)
            }
        }
    }

    private func alert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}

extension SupporterViewController {
    /// The page on its own with a Close button, for the places that open it over what the viewer was doing.
    static func sheet(placement: MidgarSignal.Placement, tasteSurface: TasteSurface = .chat) -> UINavigationController {
        let page = SupporterViewController(placement: placement, tasteSurface: tasteSurface)
        let navigation = UINavigationController(rootViewController: page)
        page.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak navigation] _ in
            navigation?.dismiss(animated: true)
        })
        return navigation
    }
}

private extension UIFont {
    var bold: UIFont {
        fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
