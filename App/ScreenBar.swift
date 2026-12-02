import UIKit
import Combine

/// Where a screen's one-press actions live. A window whose bars run down a side edge puts them in
/// the foot of that column, under the thumb that holds the phone; a window with bars across the top
/// keeps them in the navigation bar. The same items are in both places, so turning the device or
/// folding it never removes a control.
@MainActor
final class ScreenBar {
    private weak var controller: UIViewController?
    private var actions: [UIBarButtonItem] = []
    private var showsKeyboardDismiss = false
    private var isKeyboardCovering = false
    private var isSuppressed = false
    private var cancellables = Set<AnyCancellable>()

    private lazy var keyboardItem: UIBarButtonItem = {
        let item = ScreenBar.item(
            title: String(localized: "Hide Keyboard"),
            symbol: "keyboard.chevron.compact.down"
        ) { [weak self] in
            self?.controller?.view.endEditing(true)
        }
        return item
    }()

    /// A plain item with an icon and a name that works both as a toolbar item and a navigation
    /// item, and keeps its title for VoiceOver when a narrow column draws it icon-only.
    static func item(title: String, symbol: String, handler: @escaping @MainActor () -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(
            title: title,
            image: UIImage(systemName: symbol),
            target: nil,
            action: nil
        )
        item.accessibilityLabel = title
        item.primaryAction = UIAction { _ in
            MainActor.assumeIsolated { handler() }
        }
        return item
    }

    init(controller: UIViewController) {
        self.controller = controller
        observeKeyboard()
        VerticalBar.observe(controller) { [weak self] _ in
            self?.apply()
        }
        controller.registerForTraitChanges([UITraitHorizontalSizeClass.self]) {
            [weak self] (_: UIViewController, _: UITraitCollection) in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    /// The items this screen offers once, wherever the bars are. Titles stay on every item: a
    /// vertical bar may draw it icon-only, and VoiceOver and the overflow need the words.
    func set(_ actions: [UIBarButtonItem]) {
        self.actions = actions
        apply()
    }

    /// Offers a way out of the keyboard while a field holds focus and the keyboard covers part of
    /// the window. With a hardware keyboard attached the field still takes keys and the item stays
    /// out of the way.
    func setKeyboardDismiss(_ enabled: Bool) {
        guard showsKeyboardDismiss != enabled else { return }
        showsKeyboardDismiss = enabled
        apply()
    }

    /// Hides the bar for a page that owns the whole window, such as fullscreen video.
    func setSuppressed(_ suppressed: Bool) {
        guard isSuppressed != suppressed else { return }
        isSuppressed = suppressed
        apply()
    }

    /// Reads the window's current shape and puts the items where this display keeps them. Called on
    /// every layout pass, since the fold, a turn and a Share Sheet resize all change it silently.
    func apply() {
        guard let controller, controller.isViewLoaded, let navigation = controller.navigationController else { return }
        let vertical = !isSuppressed && VerticalBar.isPresent(in: controller.traitCollection)
        if vertical {
            controller.navigationItem.rightBarButtonItems = []
            var items: [UIBarButtonItem] = [UIBarButtonItem.flexibleSpace()]
            items.append(contentsOf: actions)
            if showsKeyboardDismiss, isKeyboardCovering {
                items.append(keyboardItem)
            }
            controller.setToolbarItems(items, animated: false)
            navigation.setToolbarHidden(false, animated: false)
        } else {
            controller.setToolbarItems(nil, animated: false)
            navigation.setToolbarHidden(true, animated: false)
            controller.navigationItem.rightBarButtonItems = actions
        }
    }

    private func observeKeyboard() {
        let center = NotificationCenter.default
        center.publisher(for: UIResponder.keyboardWillChangeFrameNotification) // duo-audit:ignore coverage check for a bar item, not layout avoidance
            .merge(with: center.publisher(for: UIResponder.keyboardWillHideNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                MainActor.assumeIsolated { self?.updateKeyboard(notification) }
            }
            .store(in: &cancellables)
    }

    private func updateKeyboard(_ notification: Notification) {
        guard showsKeyboardDismiss, let controller, controller.isViewLoaded,
              notification.name != UIResponder.keyboardWillHideNotification,
              let end = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = controller.view.window else {
            guard isKeyboardCovering else { return }
            isKeyboardCovering = false
            apply()
            return
        }
        let frame = controller.view.convert(end, from: window)
        let covering = frame.minY < controller.view.bounds.maxY - 1 && frame.height > 0
        guard covering != isKeyboardCovering else { return }
        isKeyboardCovering = covering
        apply()
    }
}
