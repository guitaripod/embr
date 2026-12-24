import UIKit

/// Where the poll and prediction card sits on the page (`ChannelEventController`).
extension ChannelViewController {
    func setUpEventCard() {
        events.onLayoutChange = { [weak self] in self?.view.setNeedsLayout() }
        events.onCardBuilt = { [weak self] in self?.installEventCard() }
        events.presentDetails = { [weak self] details in
            guard let self, self.presentedViewController == nil else { return }
            SheetShape.prepare(details, from: self)
            self.present(details, animated: true)
        }
        placeEventCard(in: chatContainer)
        events.bind(eventsPoller.events)
    }

    /// The poll or prediction card travels with the chat, so a full-screen stage keeps it too.
    func placeEventCard(in host: UIView) {
        eventHost = host
        installEventCard()
    }

    /// Below what gives chat alone its width on a wide window, or the card, which is never wider than 520 points, would pull
    /// the whole column in to itself.
    private static let cardFill = UILayoutPriority.required - 2

    func installEventCard() {
        guard events.hasCard, let host = eventHost, eventCard.superview !== host else { return }
        let width = eventCard.widthAnchor.constraint(lessThanOrEqualToConstant: 520)
        NSLayoutConstraint.deactivate(eventCardConstraints)
        eventBackdrop.removeFromSuperview()
        eventCard.removeFromSuperview()
        host.addSubview(eventBackdrop)
        host.addSubview(eventCard)
        let trailing: CGFloat = host === fullscreenStageView.chatPane ? -56 : -8
        let sides = host.safeAreaLayoutGuide
        let fill = eventCard.trailingAnchor.constraint(equalTo: sides.trailingAnchor, constant: trailing)
        fill.priority = Self.cardFill
        eventCardConstraints = [
            eventCard.topAnchor.constraint(equalTo: sides.topAnchor, constant: 8),
            eventCard.leadingAnchor.constraint(equalTo: sides.leadingAnchor, constant: 8),
            eventCard.trailingAnchor.constraint(lessThanOrEqualTo: sides.trailingAnchor, constant: trailing),
            fill,
            width,
            eventBackdrop.topAnchor.constraint(equalTo: host.topAnchor),
            eventBackdrop.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            eventBackdrop.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            eventBackdrop.bottomAnchor.constraint(equalTo: eventCard.bottomAnchor, constant: 4 + EventBackdropView.fade)
        ]
        NSLayoutConstraint.activate(eventCardConstraints)
    }

    /// The poll or prediction card floats over the chat's top edge on a strip of the page's background that fades
    /// out under it, so a line of chat is never half hidden above it. A short chat column keeps it folded, and a very
    /// short one goes without it: the conversation outranks the poll. The chat itself is attached after this page is
    /// built, so the card is put back on top on every pass.
    func updateEventOverlayOrder() {
        let host = eventHost ?? chatContainer
        events.hostHeightChanged(host.bounds.height, foot: host.safeAreaInsets.bottom)
        events.bringForward()
    }
}
