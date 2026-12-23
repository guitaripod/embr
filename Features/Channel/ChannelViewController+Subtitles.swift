import UIKit

extension ChannelViewController {
    /// Tells the player's subtitles what this page lays over the picture, and which language Twitch says the stream is in.
    func wireSubtitles(of video: VideoViewController) {
        video.subtitles?.obstacles = { [weak self] in self?.subtitleObstacles ?? [] }
        video.subtitles?.streamStart = { [weak self] in self?.infoView.startedAt?.timeIntervalSince1970 }
        video.subtitles?.pageToShare = { [weak self] in self?.pageToShare(at: $0) }
        video.subtitles?.barWithoutPicture = { [weak self] in
            guard let self, self.mode.showsMiniPlayer else { return nil }
            return SubtitleController.Bar(view: self.miniPlayer, button: self.miniPlayer.cardSource)
        }
        noteSpokenLanguage(spokenLanguageLabel)
    }

    /// What was said, for a listener whose page has no subtitle button because it has no picture.
    var whatWasSaidAction: UIAction? {
        guard mode.showsMiniPlayer, let subtitles = videoController?.subtitles else { return nil }
        return UIAction(title: SubtitleCopy.whatWasSaid, image: UIImage(systemName: "text.quote")) { [weak subtitles] _ in subtitles?.showList() }
    }

    /// An empty label is a page opened before Twitch was asked, which says nothing yet.
    func noteSpokenLanguage(_ label: String) {
        guard !label.isEmpty else { return }
        videoController?.listening?.setTwitchLanguage(label)
    }

    private var subtitleObstacles: [CGRect] {
        var obstacles: [CGRect] = []
        if !playerChrome.isHidden, playerChrome.alpha > 0.5, playerChrome.window != nil {
            obstacles.append(playerChrome.convert(playerChrome.bounds, to: nil))
        }
        guard fullscreenChatStage != nil else { return obstacles }
        if fullscreenStageView.layout == .glass, !fullscreenStageView.hidesChat, !fullscreenStageView.chatPane.isHidden {
            obstacles.append(fullscreenStageView.chatPane.convert(fullscreenStageView.chatPane.bounds, to: nil))
        }
        if chatTicker.window != nil, !chatTicker.isHidden, chatTicker.alpha > 0 {
            obstacles.append(chatTicker.convert(chatTicker.bounds, to: nil).insetBy(dx: 0, dy: -4))
        }
        return obstacles
    }
}
