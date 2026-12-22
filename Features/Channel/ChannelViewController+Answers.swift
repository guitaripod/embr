import EmbrCore
import UIKit

extension ChannelViewController {
    /// Looks for the chat's messages in what the streamer says, on a device that can listen.
    func watchForAnswers(in chat: ChatViewController, viewer: String?) {
        stopWatchingForAnswers()
        guard let video = videoController, let listening = video.listening, video.subtitles != nil else { return }
        let watch = AnswerWatch(chat: chat.viewModel, listening: listening, viewer: viewer, streamer: channel.broadcasterLogin)
        watch.onOwn = { [weak self] moment in self?.tellViewer(moment) }
        answerWatch = watch
        pastAnswerWatch = PastAnswerWatch(chat: chat.viewModel, listening: listening, streamer: channel.broadcasterLogin)
        answerOffer = AnswerOffer(watch: watch, listening: listening, chat: chat, streamer: streamerName)
        chat.hearAgain = { [weak video] reading in
            guard let video, video.reaches(reading.from) else { return nil }
            return { [weak video] in
                Haptics.impact(.light)
                video?.go(to: reading.from - Self.runUp)
            }
        }
    }

    /// A reading is gone back to a moment before its first word.
    static let runUp = 1.0

    func stopWatchingForAnswers() {
        answerOffer?.stop()
        answerOffer = nil
        answerWatch?.stop()
        answerWatch = nil
        pastAnswerWatch?.stop()
        pastAnswerWatch = nil
    }

    private var streamerName: String {
        channel.broadcasterName.isEmpty ? channel.broadcasterLogin : channel.broadcasterName
    }

    /// Says it over the picture, or in the chat while there is no picture to say it on.
    private func tellViewer(_ moment: AnswerWatch.Own) {
        let words: String, symbol: String, until: Double
        switch moment {
        case .coming(let reading): (words, symbol, until) = (AnswerCopy.coming, "waveform", reading.from)
        case .read(let reading): (words, symbol, until) = (AnswerCopy.reading(streamerName), "checkmark.bubble.fill", max(reading.to, reading.from + 2) + 1)
        }
        guard videoController?.subtitles?.announce(words, symbol: symbol, until: until) != true else { return }
        chatController?.viewModel.noticeSubject.send(SystemNotice(text: words))
    }
}
