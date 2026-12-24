import UIKit
import AuthenticationServices
import EmbrCore
import MidgarCore

/// The first page of a new viewer: what Embr is, on the left of a phone held sideways and on top elsewhere, and the two ways
/// in with what is agreed to by taking one. What a small window or large letters leave no room for is scrolled to.
@MainActor
final class OnboardingViewController: UIViewController {
    private let auth: AuthService
    private let onComplete: () -> Void

    private let connectButton = UIButton(type: .system)
    private let guestButton = UIButton(type: .system)
    private let activity = UIActivityIndicatorView(style: .medium)
    private let columns = UIStackView()
    private var narrowest: NSLayoutConstraint?

    init(auth: AuthService = .shared, onComplete: @escaping () -> Void) {
        self.auth = auth
        self.onComplete = onComplete
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        buildLayout()
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (page: OnboardingViewController, _) in page.layOutColumns() }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        layOutColumns()
    }

    /// Side by side on a phone held sideways, which has no room for one over the other.
    private func layOutColumns() {
        let isSideways = traitCollection.verticalSizeClass == .compact
        columns.axis = isSideways ? .horizontal : .vertical
        columns.alignment = isSideways ? .center : .fill
        columns.distribution = isSideways ? .fillEqually : .fill
        columns.spacing = isSideways ? 40 : 48
        narrowest?.constant = isSideways ? 780 : 460
    }

    private func buildLayout() {
        let logo = UIImageView(image: UIImage(systemName: "flame.fill"))
        logo.tintColor = Theme.accent
        logo.contentMode = .scaleAspectFit
        logo.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
        if !Motion.reduced { logo.addSymbolEffect(.pulse, options: .repeating) }

        let title = UILabel()
        title.text = "Embr"
        title.font = Self.font(.largeTitle, size: 40, weight: .bold)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = Theme.primaryText
        title.textAlignment = .center

        let subtitle = UILabel()
        subtitle.text = String(localized: "A fast, native Twitch client. Browse live channels, watch streams, and chat — without the bloat.")
        subtitle.font = .preferredFont(forTextStyle: .body)
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = Theme.secondaryText
        subtitle.textAlignment = .center
        subtitle.numberOfLines = 0

        configure(connectButton, title: String(localized: "Connect Twitch Account"), filled: true)
        connectButton.addTarget(self, action: #selector(connectTapped), for: .touchUpInside)

        configure(guestButton, title: String(localized: "Continue as Guest"), filled: false)
        guestButton.addTarget(self, action: #selector(guestTapped), for: .touchUpInside)

        activity.hidesWhenStopped = true
        activity.color = Theme.accent

        let header = UIStackView(arrangedSubviews: [logo, title, subtitle])
        header.axis = .vertical
        header.alignment = .center
        header.spacing = 16

        let buttons = UIStackView(arrangedSubviews: [connectButton, guestButton, makeFavoritesHint(), activity, makeLegalNotice()])
        buttons.axis = .vertical
        buttons.alignment = .fill
        buttons.spacing = 12
        buttons.setCustomSpacing(18, after: activity)

        columns.addArrangedSubview(header)
        columns.addArrangedSubview(buttons)
        let scroll = UIScrollView(), room = scroll.safeAreaLayoutGuide, content = scroll.contentLayoutGuide
        scroll.contentInsetAdjustmentBehavior = .always
        for view in [scroll, columns] { view.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll)
        scroll.addSubview(columns)

        let fullWidth = columns.widthAnchor.constraint(equalTo: room.widthAnchor, constant: -64)
        fullWidth.priority = .defaultHigh
        let narrowest = columns.widthAnchor.constraint(lessThanOrEqualToConstant: 460)
        self.narrowest = narrowest
        let noTaller = content.heightAnchor.constraint(equalTo: room.heightAnchor)
        noTaller.priority = .defaultLow
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.widthAnchor.constraint(equalTo: room.widthAnchor), content.heightAnchor.constraint(greaterThanOrEqualTo: room.heightAnchor),
            columns.centerXAnchor.constraint(equalTo: content.centerXAnchor), columns.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            columns.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 32),
            columns.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 16),
            narrowest, fullWidth, noTaller,
            connectButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            guestButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 52)
        ])
    }

    private static func font(_ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
    }

    private static func note(_ text: String, _ style: UIFont.TextStyle, size: CGFloat) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font(style, size: size)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.secondaryText
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }

    private func makeFavoritesHint() -> UIView {
        Self.note(String(localized: "No account needed: tap the star on any channel to keep it in Favorites."), .subheadline, size: 14)
    }

    private func makeLegalNotice() -> UIView {
        let notice = Self.note(String(localized: "Embr shows live Twitch chat — content created by other users that we don't control. There is zero tolerance for objectionable content or abusive behaviour: you can filter, report, and block from any message, and reports are reviewed and acted on."), .caption1, size: 12)
        let caption = Self.note(String(localized: "By continuing, you agree to our"), .caption1, size: 12)

        let terms = makeLinkButton(title: String(localized: "Terms of Use")) { [weak self] in
            self?.presentLegal(title: LegalText.termsTitle, body: LegalText.terms)
        }
        let and = Self.note(String(localized: "and"), .caption1, size: 12)
        let privacy = makeLinkButton(title: String(localized: "Privacy Policy")) { [weak self] in
            self?.presentLegal(title: LegalText.privacyTitle, body: LegalText.privacy)
        }

        let agreement = UIStackView(arrangedSubviews: [caption, WrappingRow([terms, and, privacy], spacing: 5, lineSpacing: 4)])
        agreement.axis = .vertical
        agreement.spacing = 2

        let stack = UIStackView(arrangedSubviews: [notice, agreement])
        stack.axis = .vertical
        stack.spacing = 12
        return stack
    }

    private func makeLinkButton(title: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        configuration.title = title
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.uiKit.font = Self.font(.caption1, size: 12, weight: .semibold)
            return attributes
        }
        configuration.baseForegroundColor = Theme.accent
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func presentLegal(title: String, body: String) {
        let legal = LegalViewController(title: title, body: body)
        let nav = UINavigationController(rootViewController: legal)
        legal.navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak nav] _ in nav?.dismiss(animated: true) }
        )
        present(nav, animated: true)
    }

    private func configure(_ button: UIButton, title: String, filled: Bool) {
        var configuration = filled ? UIButton.Configuration.filled() : UIButton.Configuration.plain()
        configuration.title = title
        configuration.baseBackgroundColor = filled ? Theme.accent : .clear
        configuration.baseForegroundColor = filled ? .white : Theme.accent
        configuration.cornerStyle = .large
        button.configuration = configuration
    }

    @objc private func connectTapped() {
        guard let anchor = presentationAnchor() else {
            MidgarLog.notice("onboarding login: no window anchor available", category: .auth)
            return
        }
        setBusy(true)
        Task {
            do {
                let user = try await auth.login(presentationAnchor: anchor)
                MidgarLog.info("onboarding login succeeded for \(user.login)", category: .auth)
                finish()
            } catch APIError.cancelled {
                MidgarLog.info("onboarding login cancelled by user", category: .auth)
                setBusy(false)
            } catch {
                MidgarLog.notice("onboarding login failed: \(error)", category: .auth)
                setBusy(false)
                presentLoginError()
            }
        }
    }

    private func presentationAnchor() -> ASPresentationAnchor? {
        if let window = view.window { return window }
        return UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow
    }

    @objc private func guestTapped() {
        MidgarLog.info("onboarding: continuing as guest", category: .app)
        finish()
    }

    private func finish() {
        onComplete()
    }

    private func setBusy(_ busy: Bool) {
        connectButton.isEnabled = !busy
        guestButton.isEnabled = !busy
        if busy { activity.startAnimating() } else { activity.stopAnimating() }
    }

    private func presentLoginError() {
        let alert = UIAlertController(
            title: String(localized: "Sign In Failed"),
            message: String(localized: "Could not connect your Twitch account. You can continue as a guest and sign in later."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}
