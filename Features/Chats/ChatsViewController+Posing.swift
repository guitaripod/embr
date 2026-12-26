#if DEBUG
import UIKit

extension ChatsViewController {
    /// Poses the foot of the chat in front as on a stream's page (`ChatFootTrace.pose`).
    func poseFootForScreenshot() {
        ChatFootTrace.pose { [weak self] in self?.frontChat }
    }

    /// Picks the open chats by their place in the strip, one after another every `step` seconds, through the same path a
    /// finger takes: the page pours, the chats change places and the capsules light up.
    func pickForScreenshot(_ places: [Int], every step: Double) {
        guard let place = places.first else { return }
        let index = IndexPath(item: place + 1, section: 0)
        press(stripSource.itemIdentifier(for: index))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.strip.numberOfItems(inSection: 0) > index.item else { return }
            self.press(nil)
            self.collectionView(self.strip, didSelectItemAt: index)
            self.strip.scrollToItem(at: index, at: .centeredHorizontally, animated: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + step) { [weak self] in
            self?.pickForScreenshot(Array(places.dropFirst()), every: step)
        }
    }
}
#endif
