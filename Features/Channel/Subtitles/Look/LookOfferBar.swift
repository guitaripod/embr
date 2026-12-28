import MidgarCommerce
import MidgarCore
import UIKit

/// The bar under a look someone without Founding Member is trying on: the purchase that keeps it, today's try, and the
/// way to everything else the purchase holds. Low enough for a sheet that shares the screen with the picture.
final class LookOfferBar: UIVisualEffectView {
    struct Offer {
        /// The buy button's words around a price.
        let keep: (String) -> String
        /// The button that wears the look today, or nil when today's try is taken.
        let wear: String?
        /// Where today's try went.
        let news: String?
    }

    /// Remembers what a purchase is for before it begins (true), or forgets it (false).
    var onKeep: ((Bool) -> Void)?
    var onBought: (() -> Void)?
    var onWear: (() -> Void)?

    private weak var host: UIViewController?
    private let supporter: SupporterStore
    private let buyButton = UIButton(configuration: .borderedProminent())
    private let wearButton = UIButton(configuration: .tinted())
    private let note = UILabel()
    private let moreButton = UIButton(configuration: .plain())
    private var purchasing = false
    private var reported = false
    private var offer: Offer?

    init(host: UIViewController, supporter: SupporterStore = .shared) {
        self.host = host
        self.supporter = supporter
        super.init(effect: UIBlurEffect(style: .systemChromeMaterial))
        isHidden = true
        maximumContentSizeCategory = .extraExtraExtraLarge
        buyButton.configuration?.cornerStyle = .large
        buyButton.configuration?.buttonSize = .large
        buyButton.addAction(UIAction { [weak self] _ in self?.buy() }, for: .primaryActionTriggered)
        wearButton.configuration?.cornerStyle = .large
        wearButton.configuration?.image = UIImage(systemName: "sparkles")
        wearButton.configuration?.imagePadding = 6
        wearButton.addAction(UIAction { [weak self] _ in self?.onWear?() }, for: .primaryActionTriggered)
        note.font = .preferredFont(forTextStyle: .caption1)
        note.adjustsFontForContentSizeCategory = true
        note.textColor = Theme.secondaryText
        note.textAlignment = .center
        note.numberOfLines = 0
        moreButton.configuration?.buttonSize = .small
        moreButton.accessibilityLabel = String(localized: "Everything in Founding Member")
        moreButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        moreButton.addAction(UIAction { [weak self] _ in
            guard let host = self?.host else { return }
            let sheet = SupporterViewController.sheet(placement: .feature)
            SheetShape.keepUnderHiddenBar(sheet, over: host)
            host.present(sheet, animated: true)
        }, for: .primaryActionTriggered)
        layOut()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func layOut() {
        let today = UIStackView(arrangedSubviews: [wearButton, moreButton])
        today.spacing = 4
        let content = UIStackView(arrangedSubviews: [buyButton, today, note])
        content.axis = .vertical
        content.spacing = 8
        let separator = UIView()
        separator.backgroundColor = .separator
        for part in [content, separator] {
            part.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(part)
        }
        let wide = content.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -40)
        wide.priority = .defaultHigh
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: contentView.topAnchor),
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)),
            content.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            content.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 16),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            wide,
        ])
    }

    /// Shows an offer in the look's own color, or goes away for nil.
    func show(_ offer: Offer?, tint: UIColor) {
        self.offer = offer
        if isHidden == (offer != nil) {
            isHidden = offer == nil
            superview?.setNeedsLayout()
        }
        guard let offer else { return }
        let price = supporter.product?.displayPrice
        let isMissing = price == nil && supporter.productUnavailable
        buyButton.configuration?.title = price.map(offer.keep) ?? (isMissing ? String(localized: "Try Again") : String(localized: "Loading Price…"))
        buyButton.isEnabled = !purchasing && (price != nil || isMissing)
        buyButton.configuration?.showsActivityIndicator = purchasing
        buyButton.tintColor = tint
        buyButton.configuration?.baseForegroundColor = ChatStyleControls.onColor(tint)
        wearButton.isHidden = offer.wear == nil
        wearButton.configuration?.title = offer.wear
        moreButton.configuration?.title = offer.wear == nil ? String(localized: "Everything in Founding Member") : nil
        moreButton.configuration?.image = offer.wear == nil ? nil : UIImage(systemName: "info.circle", withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3))
        note.text = isMissing ? String(localized: "Purchases are not available right now.") : offer.news
        note.isHidden = note.text == nil
        reportOnce(price: price)
    }

    /// Sends `paywall.view` the first time a price is in front of someone who can buy.
    private func reportOnce(price: String?) {
        guard !reported, price != nil else { return }
        reported = true
        MidgarPaywallMoments.noteShown(placement: .feature)
    }

    private func buy() {
        guard !purchasing else { return }
        guard supporter.product != nil else { return supporter.loadProduct() }
        purchasing = true
        onKeep?(true)
        show(offer, tint: buyButton.tintColor)
        Task { [weak self] in
            guard let supporter = self?.supporter else { return }
            let outcome = await supporter.purchase(in: self?.window?.windowScene, tryingOn: nil)
            self?.finish(outcome)
        }
    }

    /// Whatever the purchase was for is kept with it; while it waits for approval it stays remembered.
    private func finish(_ outcome: SupporterStore.Outcome) {
        purchasing = false
        if outcome != .pending { onKeep?(false) }
        show(offer, tint: buyButton.tintColor)
        switch outcome {
        case .purchased:
            Haptics.notify(.success)
            UIAccessibility.post(notification: .announcement, argument: SupporterCopy.bought(number: supporter.number))
            onBought?()
        case .pending:
            alert(String(localized: "Waiting for Approval"), String(localized: "The purchase finishes once it's approved."))
        case .cancelled:
            break
        case .failed(let message):
            Haptics.notify(.error)
            alert(String(localized: "Purchase Failed"), message)
        }
    }

    private func alert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        host?.present(alert, animated: true)
    }
}
