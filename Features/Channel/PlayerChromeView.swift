import UIKit

/// The way back and the page's own rooms, floated over the top of the picture so the video can
/// start at the top of the safe area. It takes the place of the navigation bar on a page whose
/// video has the top of the screen, and each of its buttons answers a long press with the quick
/// actions for what it does.
@MainActor
final class PlayerChromeView: UIView {

    /// The band the chrome occupies inside the player's face, which the player's own controls step below.
    static let bandHeight: CGFloat = 50

    var onBack: (() -> Void)?
    var onFavorite: (() -> Void)?
    var onVideos: (() -> Void)?
    var onChatOnly: (() -> Void)?

    var favoriteMenu: (() -> UIMenu?)?
    var videosMenu: (() -> UIMenu?)?
    var chatMenu: (() -> UIMenu?)?
    /// Told when one of the rooms' menus opens and closes, so the player's controls stay up under it.
    var onMenuPresented: ((Bool) -> Void)?

    var titleText: String? {
        get { titleLabel.text }
        set { titleLabel.text = newValue }
    }

    private static let itemSide: CGFloat = 44
    private static let edge: CGFloat = 12
    private static let spacing: CGFloat = 10
    private static let topInset: CGFloat = 6

    private let backButton = PlayerChromeView.makeButton(symbol: "chevron.left")
    private let favoriteButton = PlayerChromeView.makeButton(symbol: "star")
    private let videosButton = PlayerChromeView.makeButton(symbol: "film.stack")
    private let chatOnlyButton = PlayerChromeView.makeButton(symbol: "bubble.left.and.bubble.right")

    private let backGlass = Glass.view(cornerRadius: PlayerChromeView.itemSide / 2)
    private let actionsGlass = Glass.view(cornerRadius: PlayerChromeView.itemSide / 2)
    private let actions = UIStackView()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowRadius = 6
        label.layer.shadowOpacity = 0.6
        label.layer.shadowOffset = .zero
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        translatesAutoresizingMaskIntoConstraints = false
        buildHierarchy()
        setFavorite(false)
        setShowingChatOnly(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setFavorite(_ isFavorite: Bool) {
        setSymbol(isFavorite ? "star.fill" : "star", on: favoriteButton)
        favoriteButton.accessibilityLabel = isFavorite
            ? String(localized: "Remove from Favorites")
            : String(localized: "Add to Favorites")
    }

    func setShowingChatOnly(_ chatOnly: Bool) {
        setSymbol(chatOnly ? "tv" : "bubble.left.and.bubble.right", on: chatOnlyButton)
        chatOnlyButton.accessibilityLabel = chatOnly
            ? String(localized: "Show Video")
            : String(localized: "Chat Only")
    }

    /// A window that draws its bars down a side edge carries these three rooms in its toolbar, so
    /// the chrome keeps only the way back and the channel's name.
    func setShowsActions(_ shown: Bool) {
        actions.isHidden = !shown
        actionsGlass.isHidden = !shown || Glass.isAvailable
    }

    /// The chrome keeps the player's own controls company: it stays for as long as they do, and a tap
    /// on the picture brings both back.
    func setVisible(_ visible: Bool, animated: Bool = true) {
        isUserInteractionEnabled = visible
        accessibilityElementsHidden = !visible
        let target: CGFloat = visible ? 1 : 0
        guard target != alpha else { return }
        guard animated, !Motion.reduced else {
            alpha = target
            return
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut]) {
            self.alpha = target
        }
    }

    private func buildHierarchy() {
        backGlass.isUserInteractionEnabled = false
        backGlass.isHidden = Glass.isAvailable
        actionsGlass.isUserInteractionEnabled = false
        actionsGlass.isHidden = Glass.isAvailable
        addSubview(backGlass)
        addSubview(backButton)
        addSubview(actionsGlass)
        addSubview(actions)
        addSubview(titleLabel)

        backButton.addAction(UIAction { [weak self] _ in self?.onBack?() }, for: .touchUpInside)
        backButton.accessibilityLabel = String(localized: "Back")
        favoriteButton.addAction(UIAction { [weak self] _ in self?.onFavorite?() }, for: .touchUpInside)
        videosButton.addAction(UIAction { [weak self] _ in self?.onVideos?() }, for: .touchUpInside)
        videosButton.accessibilityLabel = String(localized: "Videos")
        chatOnlyButton.addAction(UIAction { [weak self] _ in self?.onChatOnly?() }, for: .touchUpInside)

        for button in [favoriteButton, videosButton, chatOnlyButton] {
            button.menu = deferredMenu(for: button)
            button.showsMenuAsPrimaryAction = false
            button.onMenuPresented = { [weak self] presented in self?.onMenuPresented?(presented) }
        }

        actions.axis = .horizontal
        actions.distribution = .fillEqually
        actions.alignment = .fill
        actions.spacing = Glass.isAvailable ? 6 : 0
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.addArrangedSubview(favoriteButton)
        actions.addArrangedSubview(videosButton)
        actions.addArrangedSubview(chatOnlyButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.bandHeight),

            backGlass.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.edge),
            backGlass.topAnchor.constraint(equalTo: topAnchor, constant: Self.topInset),
            backGlass.widthAnchor.constraint(equalToConstant: Self.itemSide),
            backGlass.heightAnchor.constraint(equalToConstant: Self.itemSide),

            backButton.topAnchor.constraint(equalTo: backGlass.topAnchor),
            backButton.leadingAnchor.constraint(equalTo: backGlass.leadingAnchor),
            backButton.trailingAnchor.constraint(equalTo: backGlass.trailingAnchor),
            backButton.bottomAnchor.constraint(equalTo: backGlass.bottomAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: backGlass.trailingAnchor, constant: Self.spacing),
            titleLabel.centerYAnchor.constraint(equalTo: backGlass.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: actions.leadingAnchor, constant: -Self.spacing),

            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.edge),
            actions.topAnchor.constraint(equalTo: backGlass.topAnchor),
            actions.heightAnchor.constraint(equalToConstant: Self.itemSide),

            actionsGlass.trailingAnchor.constraint(equalTo: actions.trailingAnchor),
            actionsGlass.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            actionsGlass.topAnchor.constraint(equalTo: actions.topAnchor),
            actionsGlass.bottomAnchor.constraint(equalTo: actions.bottomAnchor)
        ])
    }

    private static func makeButton(symbol: String) -> ChromeMenuButton {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .glass()
        } else {
            configuration = .plain()
        }
        configuration.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        )
        configuration.baseForegroundColor = .white
        configuration.contentInsets = .zero
        let button = ChromeMenuButton(configuration: configuration)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isPointerInteractionEnabled = true
        button.widthAnchor.constraint(equalToConstant: PlayerChromeView.itemSide).isActive = true
        return button
    }

    private func setSymbol(_ symbol: String, on button: UIButton) {
        var configuration = button.configuration ?? .plain()
        configuration.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        )
        button.configuration = configuration
    }

    /// The button's own long-press menu, built when it opens so it always reflects the page, and
    /// anchored to the button instead of lifting a copy of it off the bar.
    private func deferredMenu(for button: UIButton) -> UIMenu {
        UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self, weak button] completion in
                guard let self, let button, let menu = self.menu(for: button)?() else {
                    completion([])
                    return
                }
                completion(menu.children)
            }
        ])
    }

    private func menu(for button: UIButton) -> (() -> UIMenu?)? {
        switch button {
        case favoriteButton: return favoriteMenu
        case videosButton: return videosMenu
        case chatOnlyButton: return chatMenu
        default: return nil
        }
    }
}

/// A chrome button that says when its long-press menu comes and goes.
@MainActor
final class ChromeMenuButton: UIButton {
    var onMenuPresented: ((Bool) -> Void)?

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        onMenuPresented?(true)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        onMenuPresented?(false)
    }
}
