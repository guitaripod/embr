import MediaPlayer
import UIKit
import MidgarCore

extension VideoViewController {
    func setNowPlayingMetadata(title: String?, channelName: String?, avatarURL: URL? = nil) {
        nowPlayingTitle = title
        nowPlayingChannelName = channelName
        updateNowPlaying()
        loadArtworkIfNeeded(avatarURL)
    }

    private func loadArtworkIfNeeded(_ url: URL?) {
        guard let url, url != artworkURL else { return }
        artworkURL = url
        Task { [weak self, imageLoader] in
            let image = await imageLoader.image(for: url, targetScale: 2.0)
            guard let self, self.artworkURL == url else { return }
            guard let image else {
                self.artworkURL = nil
                return
            }
            self.nowPlayingArtwork = Self.makeArtwork(image)
            self.updateNowPlaying()
        }
    }

    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private var defaultNowPlayingTitle: String {
        switch source {
        case .live(let login): return login
        case .vod: return String(localized: "Video")
        case .clip: return String(localized: "Clip")
        }
    }

    private var defaultNowPlayingArtist: String? {
        if case .live(let login) = source { return login }
        return nil
    }

    func updateNowPlaying() {
        guard !didTeardownPlayer else { return }
        nowPlaying.update(
            title: nowPlayingTitle ?? defaultNowPlayingTitle,
            artist: nowPlayingChannelName ?? defaultNowPlayingArtist,
            isLive: !isSeekableSource && !isBehind,
            elapsed: lastProgress.current,
            duration: isSeekableSource ? lastProgress.duration : 0,
            isOn: currentState.isOn,
            isPlaying: currentState == .playing,
            rate: currentRate,
            artwork: nowPlayingArtwork
        )
        offerSkips()
    }

    func offerSkips() {
        nowPlaying.offerSkips(back: isSeekable, forward: isSeekable && (isSeekableSource || isBehind))
    }

    func registerRemoteCommands() {
        nowPlaying.register { [weak self] button in
            switch button {
            case .play: self?.playOn()
            case .pause: self?.player.pause()
            case .toggle: self?.remoteTogglePlayPause()
            case .skip(let forward): self?.skip(by: forward ? Self.skip : -Self.skip, flashes: false)
            }
        }
    }

    /// A press on the headphones while the stream waits for data asks for its sound.
    private func remoteTogglePlayPause() {
        currentState == .playing ? player.pause() : playOn()
    }
}
