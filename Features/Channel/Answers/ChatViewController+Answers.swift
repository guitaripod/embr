import EmbrCore
import UIKit

extension ChatViewController {
    /// Lets each message the streamer begins to read light up for as long as the reading takes.
    func light(_ readings: [String: ReadAloud]) {
        guard view.window != nil else { return }
        collectionView.layoutIfNeeded()
        for (id, moment) in readings {
            guard let path = dataSource.indexPath(for: id), let cell = collectionView.cellForItem(at: path) as? MessageCell else { continue }
            cell.light(for: moment.to - moment.from)
        }
    }

    /// Lays a card over the chat's foot, above the composer, with the newest line clear of it; nil takes it away.
    func showFootCard(_ card: UIView?) {
        guard canCompose, card !== footCard else { return }
        if let old = footCard {
            UIView.animate(withDuration: 0.2) { old.alpha = 0 } completion: { _ in old.removeFromSuperview() }
        }
        footCard = card
        if let card {
            card.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(card)
            let width = card.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -ChatMetrics.edge * 2)
            width.priority = .init(999)
            NSLayoutConstraint.activate([
                card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                card.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
                width,
                card.bottomAnchor.constraint(equalTo: moderationBar.topAnchor, constant: -ChatMetrics.edge)
            ])
            card.alpha = 0
            card.transform = Motion.reduced ? .identity : CGAffineTransform(translationX: 0, y: 14)
            view.layoutIfNeeded()
        }
        UIView.animate(withDuration: 0.32, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            card?.alpha = 1
            card?.transform = .identity
            self.applyPillRoom()
        }
    }
}
