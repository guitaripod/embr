import UIKit
import Combine
import EmbrCore
import MidgarCommerce
import MidgarCore
import MidgarOffersUI

/// Studio Pro's paywall on iPhone and iPad: what Pro adds, the three plans with the yearly one chosen and set against
/// the monthly, one button to buy, Restore, and the terms with working links.
final class StudioProViewController: UIViewController {
    private let pro: StudioProStore
    /// The plan the person picked. Until they do, the one a campaign lowers stands chosen, and without one the yearly.
    private var picked: String?
    private var planViews: [String: StudioPlanView] = [:]
    private let buyButton = UIButton(configuration: .filled())
    private let status = UILabel()
    private lazy var restoreButton = link(String(localized: "Restore Purchases")) { [weak self] in self?.restore() }
    private var cancellables = Set<AnyCancellable>()
    private var buying = false

    init(pro: StudioProStore = .shared) {
        self.pro = pro
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The page with a bar over it that is as dark as the page, whatever the look of the page beneath.
    static func sheet() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: StudioProViewController())
        navigation.overrideUserInterfaceStyle = .dark
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = StudioPalette.background
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        build()
        pro.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &cancellables)
        pro.loadProducts()
        refresh()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        pro.notePlansShown()
    }

    private func build() {
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let eyebrow = label(String(localized: "EMBR STUDIO PRO", comment: "Paywall eyebrow"), style: .footnote, weight: .heavy, color: StudioPalette.emberLight)
        let title = label(String(localized: "Run your stream from anywhere in the room.", comment: "Paywall title, iPhone"), style: .largeTitle, weight: .heavy, color: StudioPalette.text)
        let features = UIStackView(arrangedSubviews: [
            point("timer", String(localized: "Snooze and run ad breaks from your phone, iPad or Apple TV", comment: "Paywall feature")),
            point("speaker.wave.2.fill", String(localized: "Alert sounds for raids, gifts, cheers and ads", comment: "Paywall feature")),
            point("chart.bar.fill", String(localized: "A recap after every stream", comment: "Paywall feature")),
            point("shield.lefthalf.filled", String(localized: "Moderator mode for channels you moderate", comment: "Paywall feature")),
            point("text.bubble.fill", String(localized: "Quick messages and ad announcements in chat", comment: "Paywall feature")),
        ])
        features.axis = .vertical
        features.spacing = 14
        let plans = UIStackView()
        plans.axis = .vertical
        plans.spacing = 10
        for id in StudioProStore.productIDs {
            let plan = StudioPlanView()
            plan.addAction(UIAction { [weak self] _ in
                self?.picked = id
                Haptics.selection()
                self?.refresh()
            }, for: .touchUpInside)
            planViews[id] = plan
            plans.addArrangedSubview(plan)
        }
        buyButton.configuration?.cornerStyle = .capsule
        buyButton.configuration?.baseBackgroundColor = StudioPalette.ember
        buyButton.configuration?.baseForegroundColor = .white
        buyButton.configuration?.buttonSize = .large
        buyButton.addAction(UIAction { [weak self] _ in self?.buy() }, for: .primaryActionTriggered)
        status.font = .preferredFont(forTextStyle: .footnote)
        status.adjustsFontForContentSizeCategory = true
        status.textColor = StudioPalette.emberLight
        status.numberOfLines = 0
        status.textAlignment = .center
        let links = WrappingRow([
            restoreButton,
            link(String(localized: "Terms of Use", comment: "Paywall link")) { [weak self] in self?.openWebLink(LegalText.termsURL) },
            link(String(localized: "Privacy Policy", comment: "Paywall link")) { [weak self] in self?.openWebLink(LegalText.privacyURL) },
        ])
        let legal = label(String(localized: "Subscriptions renew automatically until cancelled at least 24 hours before the period ends, and are charged to your Apple Account. Manage or cancel them in your Apple Account's subscription settings. Chat, alerts, moderating your own channel and the sample stream stay free.", comment: "Paywall legal text"), style: .caption2, weight: .regular, color: StudioPalette.muted)
        let column = UIStackView(arrangedSubviews: [eyebrow, title, features, plans, buyButton, status, links, legal])
        column.axis = .vertical
        column.spacing = 20
        column.setCustomSpacing(8, after: eyebrow)
        column.setCustomSpacing(28, after: features)
        column.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(column)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            column.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            scroll.upAndDownOnly(),
        ])
    }

    private func link(_ title: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(configuration: .plain(), primaryAction: UIAction { _ in action() })
        button.configuration?.title = title
        button.configuration?.titleLineBreakMode = .byTruncatingTail
        return button
    }

    /// A text in the size `style` has for everyone, which then grows with the reader's letters. The size `style` has for the
    /// reader would grow a second time.
    private func label(_ text: String, style: UIFont.TextStyle, weight: UIFont.Weight, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text.holdingNames
        let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        label.font = .heading(style, size: size, weight: weight)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }

    private func point(_ symbol: String, _ text: String) -> UIView {
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = StudioPalette.emberLight
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)
        icon.widthAnchor.constraint(equalToConstant: CGSize(width: 28, height: 28).grown(with: .body).width).isActive = true
        let row = UIStackView(arrangedSubviews: [icon, label(text, style: .body, weight: .medium, color: StudioPalette.text)])
        row.spacing = 12
        row.alignment = .center
        return row
    }

    private func refresh() {
        let plans = pro.plans
        for plan in plans {
            show(plan, selected: selected == plan.id)
        }
        let isOffered = plans.contains(where: \.isOffered)
        restoreButton.configuration?.title = isOffered ? MidgarPlanOffer.alreadyHaveIt : String(localized: "Restore Purchases")
        restoreButton.superview?.invalidateIntrinsicContentSize()
        restoreButton.superview?.setNeedsLayout()
        if isOffered, viewIfLoaded?.window != nil { pro.notePlansShown() }
        if pro.isSubscriber {
            buyButton.configuration?.title = String(localized: "Studio Pro Is Yours", comment: "Paywall button")
            buyButton.isEnabled = false
            status.text = String(localized: "Every Studio Pro feature is yours on iPhone, iPad and Apple TV.", comment: "Studio Pro settings").holdingNames
            return
        }
        buyButton.configuration?.title = selected == StudioProStore.lifetimeID
            ? String(localized: "Buy Studio Pro", comment: "Paywall button")
            : String(localized: "Subscribe", comment: "Paywall button")
        buyButton.configuration?.showsActivityIndicator = buying
        buyButton.isEnabled = price(of: selected) != nil && !buying
        if case .active(let ends) = pro.weekPhase() {
            status.text = String(localized: "Your free week has \(StudioProWeek.daysLeft(until: ends, now: Date())) days left. Nothing is charged when it ends.", comment: "Paywall status")
        } else if pro.productsUnavailable, !previewsPrices {
            status.text = String(localized: "The App Store can't be reached right now.", comment: "Paywall status")
        } else {
            status.text = nil
        }
    }

    private var selected: String {
        picked ?? pro.plans.first(where: \.isOffered)?.id ?? StudioProStore.yearlyID
    }

    private func show(_ plan: StudioPlan, selected: Bool) {
        let shown = price(of: plan.id) ?? "…"
        let title: String, price: String, badge: String?
        switch plan.id {
        case StudioProStore.yearlyID:
            title = String(localized: "Yearly", comment: "Paywall plan")
            price = String(localized: "\(shown) a year", comment: "Paywall plan price")
            badge = yearlySaving.map { String(localized: "Save \($0)%", comment: "Paywall plan saving") }
        case StudioProStore.monthlyID:
            title = String(localized: "Monthly", comment: "Paywall plan")
            price = String(localized: "\(shown) a month", comment: "Paywall plan price")
            badge = nil
        default:
            title = String(localized: "Lifetime", comment: "Paywall plan")
            price = String(localized: "\(shown) once", comment: "Paywall plan price")
            badge = String(localized: "Pay once", comment: "Paywall plan badge")
        }
        guard let view = planViews[plan.id] else { return }
        view.show(title: title, price: price, badge: plan.badge ?? badge, campaign: plan, selected: selected)
        view.isEnabled = self.price(of: plan.id) != nil
    }

    /// A plan's price from the App Store, or the US price App Store Connect lists while previewing.
    private func price(of id: String) -> String? {
        if let price = pro.plan(id).price { return price }
        guard previewsPrices else { return nil }
        return [StudioProStore.yearlyID: "$29.99", StudioProStore.monthlyID: "$3.99", StudioProStore.lifetimeID: "$79.99"][id]
    }

    private var yearlySaving: Int? {
        pro.yearlySavingPercent ?? (previewsPrices ? 37 : nil)
    }

    /// A DEBUG screenshot run launched by `simctl` has no StoreKit to answer from, so it previews the listed prices.
    private var previewsPrices: Bool {
        #if DEBUG
        ScreenshotHarness.previewStudioPrices
        #else
        false
        #endif
    }

    private func buy() {
        guard !buying else { return }
        buying = true
        refresh()
        let id = pro.plan(selected).productID
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.pro.purchase(id, in: self.view.window?.windowScene)
            self.buying = false
            switch outcome {
            case .purchased:
                Haptics.notify(.success)
                self.dismiss(animated: true)
            case .pending:
                self.status.text = String(localized: "Waiting for approval. Studio Pro turns on when it's approved.", comment: "Paywall status")
            case .cancelled:
                break
            case .failed(let message):
                self.status.text = message
            }
            self.refresh()
        }
    }

    private func restore() {
        Task { [weak self] in
            let restored = await self?.pro.restore() ?? false
            if restored {
                self?.dismiss(animated: true)
            } else {
                self?.status.text = String(localized: "This Apple Account has no Studio Pro purchase.", comment: "Paywall status")
            }
        }
    }
}

/// One plan on the paywall: its name, price and a badge, with a ring when chosen. The badge ends the row, and stands under the
/// price where large letters would leave the plan's name too little room beside it.
final class StudioPlanView: UIControl {
    private let titleLabel = UILabel()
    private let priceLabel = UILabel()
    private let detailLabel = UILabel()
    private let badge = UILabel()
    private let check = UIImageView()
    private let row = UIStackView()
    private let text = UIStackView()
    private let foot = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = StudioPalette.panel
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.borderWidth = 1.5
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = StudioPalette.text
        titleLabel.numberOfLines = 0
        priceLabel.font = .preferredFont(forTextStyle: .subheadline)
        priceLabel.adjustsFontForContentSizeCategory = true
        priceLabel.textColor = StudioPalette.muted
        priceLabel.numberOfLines = 0
        detailLabel.font = .preferredFont(forTextStyle: .footnote)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = StudioPalette.emberLight
        detailLabel.numberOfLines = 0
        badge.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .heavy))
        badge.textColor = UIColor(white: 0.05, alpha: 1)
        badge.backgroundColor = StudioPalette.emberLight
        badge.layer.cornerRadius = 8
        badge.clipsToBounds = true
        check.contentMode = .center
        [titleLabel, priceLabel, detailLabel, foot].forEach(text.addArrangedSubview)
        text.axis = .vertical
        text.spacing = 2
        text.setCustomSpacing(6, after: detailLabel)
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        foot.addArrangedSubview(UIView())
        [check, text, badge].forEach(row.addArrangedSubview)
        row.spacing = 12
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            check.widthAnchor.constraint(equalToConstant: 26),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        placeBadge()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (self: StudioPlanView, _) in
            self.placeBadge()
        }
    }

    private func placeBadge() {
        if traitCollection.stacksRows { foot.adopt(badge, at: 0) } else { row.adopt(badge) }
        foot.isHidden = !traitCollection.stacksRows || badge.isHidden
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }

    /// A plain control fires only touch events, so VoiceOver's activation sends the same tap.
    override func accessibilityActivate() -> Bool {
        sendActions(for: .touchUpInside)
        return true
    }

    /// While a campaign lowers the plan its regular price stands struck through before the price it has now, and the
    /// campaign's own line under both.
    func show(title: String, price: String, badge text: String?, campaign: StudioPlan? = nil, selected: Bool) {
        titleLabel.text = title
        priceLabel.attributedText = Self.line(price: price, regular: campaign?.regularPrice)
        detailLabel.text = campaign?.detail
        detailLabel.isHidden = campaign?.detail == nil
        badge.text = text.map { "  \($0)  " }
        badge.isHidden = text == nil
        placeBadge()
        check.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        check.tintColor = selected ? StudioPalette.emberLight : StudioPalette.muted
        layer.borderColor = (selected ? StudioPalette.ember : StudioPalette.line).cgColor
        accessibilityLabel = [title, campaign?.spokenRegularPrice, price, text, campaign?.detail].compactMap { $0 }.joined(separator: ", ")
        accessibilityTraits = selected ? [.button, .selected] : .button
    }

    private static func line(price: String, regular: String?) -> NSAttributedString {
        guard let regular else { return NSAttributedString(string: price) }
        let line = NSMutableAttributedString(string: regular, attributes: [.strikethroughStyle: NSUnderlineStyle.single.rawValue])
        line.append(NSAttributedString(string: "  "))
        line.append(NSAttributedString(string: price, attributes: [.foregroundColor: StudioPalette.text]))
        return line
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.5 }
    }
}
