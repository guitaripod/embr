#if DEBUG
import UIKit

/// Writes down twice a second what a store panel lifts out of a picture and where it is: the subtitle, the news over the
/// picture and the viewer's own message, each with its words. scripts/capture-store-panels.py tells by it whether a
/// picture caught them; asking for VoiceOver's tree from outside takes ten seconds and more on a busy Mac, and by then
/// they are gone.
@MainActor
enum ScreenshotPlaces {
    private struct Part: Encodable {
        let text: String
        let frame: [Double]
    }

    private struct Page: Encodable {
        let at: Double
        let parts: [String: Part]
    }

    static func start() {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
        let file = library.appending(path: "Logs/places.json")
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { write(to: file) } }
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func write(to file: URL) {
        var parts: [String: Part] = [:]
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { collect(from: $0, into: &parts) }
        }
        try? JSONEncoder().encode(Page(at: Date().timeIntervalSince1970, parts: parts)).write(to: file, options: .atomic)
    }

    private static func collect(from view: UIView, into parts: inout [String: Part]) {
        guard !view.isHidden, view.alpha > 0.01 else { return }
        let text = (view as? UIButton)?.configuration?.title ?? view.accessibilityLabel ?? ""
        if !text.isEmpty, !view.bounds.isEmpty, let name = name(of: view, saying: text), parts[name] == nil {
            let frame = view.convert(view.bounds, to: nil)
            parts[name] = Part(text: text, frame: [frame.minX, frame.minY, frame.width, frame.height].map(Double.init))
        }
        view.subviews.forEach { collect(from: $0, into: &parts) }
    }

    private static func name(of view: UIView, saying text: String) -> String? {
        switch view.accessibilityIdentifier {
        case "player.subtitles": "subtitle"
        case "player.news": "news"
        default: view is UICollectionViewCell && text.hasPrefix("\(DemoWorld.userLogin):") ? "message" : nil
        }
    }
}
#endif
