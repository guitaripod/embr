import EmbrCore
import UIKit

extension ClipFeedViewController: UICollectionViewDataSource, UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        clips.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ClipFeedCell.reuseIdentifier, for: indexPath) as? ClipFeedCell else {
            return UICollectionViewCell()
        }
        let clip = clips[indexPath.item]
        cell.delegate = self
        cell.isRoom = room != nil
        applyLayout(to: cell)
        cell.configure(with: clip, images: images, hidesTitle: filter.shouldHide(clip.title), saved: library.isSaved(clipID: clip.id))
        cell.setChannelLink(channelLink?(clip))
        if holdsPlayback { cell.holdForGate() }
        if let player = players.existingPlayer(for: clip.id) {
            cell.attach(player)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let urls = indexPaths.compactMap { clips.indices.contains($0.item) ? clips[$0.item].thumbnailURL : nil }
        images.prefetch(urls)
    }
}

extension ClipFeedViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? ClipFeedCell, clips.indices.contains(indexPath.item) else { return }
        cell.isRoom = room != nil
        applyLayout(to: cell)
        if holdsPlayback { cell.holdForGate() }
        if let player = players.existingPlayer(for: clips[indexPath.item].id), cell.attachedPlayer !== player {
            cell.attach(player)
        }
        updateCarouselFocus()
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? ClipFeedCell else { return }
        cell.setBuffering(false)
        cell.attach(nil)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard metrics.isCarousel else { return }
        updateCarouselFocus()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        settle()
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard !metrics.isCarousel else {
            guard metrics.step > 0 else { return }
            let offset = scrollView.contentOffset.x
            var index = Int((offset / metrics.step).rounded())
            if abs(velocity.x) > 0.25 {
                index = velocity.x > 0 ? Int(floor(offset / metrics.step)) + 1 : Int(ceil(offset / metrics.step)) - 1
            }
            index = min(max(index, 0), max(clips.count - 1, 0))
            targetContentOffset.pointee = CGPoint(x: metrics.offset(for: index), y: 0)
            return
        }
        if room == nil, currentIndex == 0, scrollView.contentOffset.y < -Self.dismissPull {
            close()
        }
    }
}
