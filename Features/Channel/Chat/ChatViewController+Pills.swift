import UIKit

/// The capsules at the foot of the chat: how many new messages wait below, the look being tried on, and whether the chat
/// went back with the picture.
extension ChatViewController {
    func setUpPills() {
        newMessagesPill.isHidden = true
        newMessagesPill.onTap = { [weak self] in self?.jumpToLatest() }
        lookTastePill.onKeep = { [weak self] in self?.presentFittingRoom() }
        lookTastePill.onShownChange = { [weak self] _ in self?.applyPillRoom() }
        for pill in pills {
            pill.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(pill)
            NSLayoutConstraint.activate([
                pill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                pill.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -2 * ChatMetrics.edge),
            ])
        }
        applyPillRoom()
    }

    private var pills: [UIView] { [lookTastePill, pastPill, newMessagesPill] }

    /// The pills ride just above wherever the newest line rests.
    func pinPills(above anchor: NSLayoutYAxisAnchor) {
        NSLayoutConstraint.activate(pills.map { $0.bottomAnchor.constraint(equalTo: anchor, constant: -ChatMetrics.edge) })
    }

    /// Keeps the newest line clear of a pill that stays and of a card over the chat's foot.
    func applyPillRoom() {
        let staying: [UIView] = (lookTastePill.reservesRoom ? [lookTastePill] : []) + (pastPill.shown != nil ? [pastPill] : [])
        let pill = staying.map { $0.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height }.max() ?? 0
        let tallest = max(pill, footCard?.bounds.height ?? 0)
        pillRoom = tallest > 0 ? tallest + ChatMetrics.edge : 0
        applyListInsets()
    }

    /// Messages waiting below take the spot from the pill that stays, and the past takes it from a look.
    func updatePills(for snapshot: ChatSnapshot) {
        let waiting = snapshot.isPaused && snapshot.newCount > 0
        if waiting { newMessagesPill.setCount(snapshot.newCount) }
        newMessagesPill.setShown(waiting)
        pastPill.givesWay = waiting
        lookTastePill.givesWay = waiting || pastPill.shown != nil
    }

    /// The fitting room, from the look being tried on in this chat.
    private func presentFittingRoom() {
        present(SupporterViewController.sheet(placement: .feature), animated: true)
    }
}
