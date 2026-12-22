import MidgarCore
import SwiftUI
import Translation
import UIKit

/// Brings two languages onto the device for Apple's translation, through the system's own sheet that says how large they
/// are and asks. The one door Apple opens for it is a SwiftUI translation task, hosted invisibly over the page that asks.
@MainActor
final class TranslationDownloader {
    static let shared = TranslationDownloader()

    private var host: UIViewController?

    /// True once the languages are on the device; false when the viewer said no, or another sheet is already up.
    func download(from source: Locale.Language, to target: Locale.Language, over presenter: UIViewController) async -> Bool {
        guard host == nil else { return false }
        let configuration = TranslationSession.Configuration(source: source, target: target)
        return await withCheckedContinuation { continuation in
            let host = UIHostingController(rootView: TranslationDownloadPrompt(configuration: configuration) { [weak self] ready in
                self?.dismissHost()
                MidgarLog.info("translation \(source.minimalIdentifier) to \(target.minimalIdentifier): \(ready ? "on the device" : "not downloaded")", category: .chat)
                continuation.resume(returning: ready)
            })
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            host.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            presenter.addChild(host)
            presenter.view.addSubview(host.view)
            host.didMove(toParent: presenter)
            self.host = host
            MidgarLog.info("translation download asked \(source.minimalIdentifier) to \(target.minimalIdentifier)", category: .chat)
        }
    }

    private func dismissHost() {
        guard let host else { return }
        self.host = nil
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
    }
}

/// An empty view whose only job is the translation task that brings up the system's language download sheet.
private struct TranslationDownloadPrompt: View {
    let configuration: TranslationSession.Configuration
    let finished: @MainActor (Bool) -> Void

    var body: some View {
        Color.clear.translationTask(configuration) { session in
            nonisolated(unsafe) let session = session
            let ready: Bool
            do {
                try await session.prepareTranslation()
                ready = true
            } catch {
                ready = false
            }
            finished(ready)
        }
    }
}
