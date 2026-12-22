import AVFoundation
import EmbrCore

/// Subtitles the player draws by itself, for picture in picture, where nothing of the page is on screen.
extension HLSVideoPlayer {
    /// Whether what plays has a place for them: a live stream whose master is read on the device. What a viewer went back
    /// to and Hyper play a variant alone, the running recording stops when it gets them, and a past broadcast comes from
    /// the worker.
    var offersCaptions: Bool {
        captions != nil && !isAudioOnly && playsDirect && !pinsVariant && !isBehind
    }

    /// Reads what they need beforehand, since a player that has to wait for its first list of captions stops the picture.
    func readyCaptions() async -> Bool {
        guard offersCaptions, let playlistLoader else { return false }
        return await playlistLoader.readyCaptions()
    }

    /// Whether a stream's own captions, which the player shows for viewers who want them everywhere in iOS, give way to the
    /// subtitles of the page, so there are never two on one picture.
    var withholdsOwnCaptions: Bool {
        get { !player.appliesMediaSelectionCriteriaAutomatically }
        set {
            guard newValue != withholdsOwnCaptions else { return }
            player.appliesMediaSelectionCriteriaAutomatically = !newValue
            guard let item = currentItem else { return }
            Task {
                guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible), item === currentItem,
                      item.currentMediaSelection.selectedMediaOption(in: group)?.displayName != CaptionTrack.name else { return }
                showOwnCaptions(of: item, in: group)
            }
        }
    }

    private func showOwnCaptions(of item: AVPlayerItem, in group: AVMediaSelectionGroup) {
        withholdsOwnCaptions ? item.select(nil, in: group) : item.selectMediaOptionAutomatically(in: group)
    }

    /// Has the player draw what the page writes into `captions` on `item`, or go back to what the viewer set for a
    /// stream's own captions in iOS. False when there is nothing to draw on.
    func drawCaptions(_ isOn: Bool, on item: AVPlayerItem) async -> Bool {
        guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible), item === currentItem else { return false }
        guard isOn else {
            showOwnCaptions(of: item, in: group)
            return true
        }
        guard let own = group.options.first(where: { $0.displayName == CaptionTrack.name }) else { return false }
        item.select(own, in: group)
        return true
    }
}
