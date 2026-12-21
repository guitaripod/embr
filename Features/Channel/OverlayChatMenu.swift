import UIKit

/// The Overlay chat card's own menu, shared by full-screen streams and full-screen VODs so both
/// offer the same backdrop, side, width, hide and message box choices in the same order.
@MainActor
enum OverlayChatMenu {
    static func elements(
        settings: Settings,
        hidden: Bool,
        canCompose: Bool,
        onToggleHidden: @escaping () -> Void,
        onSendMessage: (() -> Void)?,
        onChange: @escaping ((inout Settings) -> Void) -> Void
    ) -> [UIMenuElement] {
        let backdrops = OverlayChatBackdrop.allCases.map { backdrop in
            UIAction(title: backdrop.title, state: backdrop == settings.overlayChatBackdrop ? .on : .off) { _ in
                onChange { value in value.overlayChatOpacity = backdrop.stored }
            }
        }
        let edges = OverlayChatEdge.allCases.map { edge in
            UIAction(title: edge.title, state: edge == settings.overlayChatEdge ? .on : .off) { _ in
                onChange { value in value.overlayChatSide = edge == .trailing ? nil : edge.rawValue }
            }
        }
        let customWidth = settings.overlayChatWidthPoint != nil
        let sizes = OverlayChatSize.allCases.map { size in
            UIAction(title: size.title, state: !customWidth && size == settings.overlayChatSize ? .on : .off) { _ in
                onChange { value in
                    value.overlayChatWidth = size == .standard ? nil : size.rawValue
                    value.overlayChatWidthPoints = nil
                }
            }
        }
        var elements: [UIMenuElement] = [
            UIAction(
                title: String(localized: "Hide Overlay Chat"),
                image: UIImage(systemName: hidden ? "rectangle.slash.fill" : "rectangle.slash"),
                state: hidden ? .on : .off
            ) { _ in onToggleHidden() },
            UIMenu(
                title: String(localized: "Overlay Opacity"),
                subtitle: settings.overlayChatBackdrop.title,
                image: UIImage(systemName: "circle.lefthalf.filled"),
                children: backdrops
            ),
            UIMenu(
                title: String(localized: "Overlay Side"),
                subtitle: settings.overlayChatEdge.title,
                image: UIImage(systemName: "rectangle.lefthalf.inset.filled.arrow.left"),
                children: edges
            ),
            UIMenu(
                title: String(localized: "Overlay Width"),
                subtitle: customWidth ? String(localized: "Custom") : settings.overlayChatSize.title,
                image: UIImage(systemName: "arrow.left.and.right"),
                children: sizes
            )
        ]
        if canCompose {
            elements.append(UIAction(
                title: String(localized: "Message Box"),
                image: UIImage(systemName: "character.cursor.ibeam"),
                state: settings.overlayChatComposerShown ? .on : .off
            ) { _ in
                onChange { value in value.overlayChatComposer = value.overlayChatComposerShown ? false : nil }
            })
        }
        if canCompose, !settings.overlayChatComposerShown, !hidden, let onSendMessage {
            elements.append(UIAction(
                title: String(localized: "Send a Message"),
                image: UIImage(systemName: "square.and.pencil")
            ) { _ in onSendMessage() })
        }
        return [UIMenu(options: .displayInline, children: elements)]
    }
}

/// The Overlay chat card's look, shared by the full-screen stream stage and the VOD stage.
@MainActor
enum OverlayChatCardStyle {
    static func install(on host: UIView, backdrop chosen: OverlayChatBackdrop) -> UIView {
        host.layer.cornerRadius = 22
        host.layer.cornerCurve = .continuous
        host.clipsToBounds = true
        host.layer.borderWidth = chosen.drawsEdge ? 0.5 : 0
        host.overrideUserInterfaceStyle = .dark
        host.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        let backdrop = backdropView(chosen)
        host.insertSubview(backdrop, at: 0)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: host.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        return backdrop
    }

    /// Swaps the card's backdrop for another in place, as a drag on the handle steps through them, without building the
    /// card again.
    static func restyle(_ host: UIView, replacing old: UIView?, with chosen: OverlayChatBackdrop) -> UIView {
        old?.removeFromSuperview()
        return install(on: host, backdrop: chosen)
    }

    static func reset(_ host: UIView) {
        host.layer.cornerRadius = 0
        host.clipsToBounds = false
        host.layer.borderWidth = 0
        host.overrideUserInterfaceStyle = .unspecified
    }

    private static func backdropView(_ backdrop: OverlayChatBackdrop) -> UIView {
        guard backdrop != .glass else {
            return Glass.view(cornerRadius: 0, tint: UIColor.black.withAlphaComponent(0.45))
        }
        let film = UIView()
        film.translatesAutoresizingMaskIntoConstraints = false
        film.isUserInteractionEnabled = false
        film.backgroundColor = UIColor.black.withAlphaComponent(backdrop.dimming)
        return film
    }
}
