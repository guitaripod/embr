import EmbrCore
import UIKit

/// What a past broadcast is told about its streamer's words: whose they are, in which language, what lies over the
/// picture, and which messages of the replayed chat they answer.
extension VODViewController {
    func wireSubtitles() {
        guard let subtitles = video.subtitles else { return }
        subtitles.setChannel(vod.userLogin)
        subtitles.obstacles = { [weak self] in self?.subtitleObstacles ?? [] }
        subtitles.pageToShare = { [vod] in .video(vod, at: $0 - SharePage.runUp) }
        Task { [weak self, vod] in
            let language = vod.language != nil ? vod.language : try? await TwitchAPIClient.shared.videos(ids: [vod.id]).first?.language
            self?.video.listening?.setTwitchLanguage(language ?? "other")
        }
    }

    private var subtitleObstacles: [CGRect] {
        guard isFullscreenApplied else { return [] }
        var obstacles: [CGRect] = []
        if !playerChrome.isHidden, playerChrome.alpha > 0.5 { obstacles.append(playerChrome.convert(playerChrome.bounds, to: nil)) }
        let card = overlayStageView.chatPane
        if !overlayStageView.hidesChat, !card.isHidden { obstacles.append(card.convert(card.bounds, to: nil)) }
        return obstacles
    }

    /// Marks the messages the streamer reads aloud as the replay comes to them. Only a whole broadcast's chat lies on the
    /// broadcast's own clock; a highlight begins somewhere in the middle of one.
    func watchForAnswers(in chat: ChatViewController) {
        guard video.subtitles != nil, let listening = video.listening, vod.type == "archive" else { return }
        let start = RunningRecording(id: vod.id, createdAt: vod.createdAt).zero
        let watch = PastAnswerWatch(chat: chat.viewModel, listening: listening, streamer: vod.userLogin) { $0.timestamp.timeIntervalSince1970 - start }
        answerWatch = watch
        chat.viewModel.arrivalsSubject.sink { [weak watch] in watch?.take($0) }.store(in: &cancellables)
        chat.hearAgain = { [weak video] reading in
            guard let video else { return nil }
            return { [weak video] in
                Haptics.impact(.light)
                video?.go(to: reading.from - ChannelViewController.runUp)
            }
        }
    }
}
