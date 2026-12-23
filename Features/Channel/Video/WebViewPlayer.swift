import WebKit
import Combine
import UIKit
import EmbrCore
import MidgarCore

@MainActor
final class WebViewPlayer: NSObject, VideoPlaying {

    var view: UIView { webView }

    var statePublisher: AnyPublisher<VideoState, Never> { stateSubject.eraseToAnyPublisher() }
    /// Whether Twitch's own viewer gate (the content classification or mature notice with its Start Watching button)
    /// is in front of the stream, which only the viewer may accept.
    var viewerGatePublisher: AnyPublisher<Bool, Never> { viewerGateSubject.removeDuplicates().eraseToAnyPublisher() }
    var latencyPublisher: AnyPublisher<TimeInterval?, Never> { latencySubject.eraseToAnyPublisher() }
    var adBreakPublisher: AnyPublisher<TimeInterval?, Never> { Empty().eraseToAnyPublisher() }
    var progressPublisher: AnyPublisher<PlaybackProgress, Never> { Empty().eraseToAnyPublisher() }

    func seekToLive() {}
    func seek(to seconds: TimeInterval) {}
    func setRate(_ rate: Float) {}

    private(set) var availableQualities: [StreamQuality] = []
    private(set) var currentQuality: StreamQuality?

    private let stateSubject = CurrentValueSubject<VideoState, Never>(.idle)
    private let viewerGateSubject = CurrentValueSubject<Bool, Never>(false)
    private let latencySubject = CurrentValueSubject<TimeInterval?, Never>(nil)
    private let workerBaseURL: URL
    private let parentHost: String
    private var muted = false
    /// Twitch's player starts by itself as soon as it is there, which a viewer who paused it meanwhile does not want.
    private(set) var playbackIntended = true

    private let messageProxy = WeakScriptMessageHandler()

    private lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let controller = WKUserContentController()
        messageProxy.target = self
        controller.add(messageProxy, name: "embrPlayer")
        controller.addUserScript(Self.viewerGateWatch)
        configuration.userContentController = controller
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        return webView
    }()

    /// Runs in Twitch's player frame too, where the gate lives, and reports when its accept button comes and goes.
    private static let viewerGateWatch = WKUserScript(
        source: """
        (function(){
          if (!/(^|\\.)twitch\\.tv$/.test(location.hostname)) return;
          var gate = '[data-a-target="content-classification-gate-overlay-start-watching-button"],[data-a-target="player-overlay-mature-accept"]';
          var shown = false;
          function check(){
            var now = !!document.querySelector(gate);
            if (now === shown) return;
            shown = now;
            try { window.webkit.messageHandlers.embrPlayer.postMessage(now ? "gate:on" : "gate:off"); } catch (e) {}
          }
          new MutationObserver(check).observe(document.documentElement, { childList: true, subtree: true });
          check();
        })();
        """,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: false
    )

    init(
        workerBaseURL: URL = Configuration.current.workerBaseURL,
        parentHost: String = "embr.twitch.tv"
    ) {
        self.workerBaseURL = workerBaseURL
        self.parentHost = parentHost
        super.init()
    }

    func load(_ resolution: PlaybackResolution) {
        availableQualities = resolution.qualities
        currentQuality = nil
        playbackIntended = true
        stateSubject.send(.loading)

        if let channel = channelLogin(from: resolution.masterPlaylistURL) {
            loadEmbed(channel: channel)
        } else {
            loadDirect(resolution.masterPlaylistURL)
        }
    }

    func loadChannel(_ login: String) {
        availableQualities = []
        currentQuality = nil
        playbackIntended = true
        stateSubject.send(.loading)
        loadEmbed(channel: login)
    }

    func play() {
        playbackIntended = true
        evaluate("if (window.embrPlayer) { window.embrPlayer.play(); }")
    }

    func pause() {
        playbackIntended = false
        evaluate("if (window.embrPlayer) { window.embrPlayer.pause(); }")
    }

    func setQuality(_ quality: StreamQuality) {
        currentQuality = isAuto(quality) ? nil : quality
        let group = isAuto(quality) ? "auto" : quality.name
        let encoded = (try? JSONEncoder().encode(group)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"auto\""
        evaluate("if (window.embrPlayer) { window.embrPlayer.setQuality(\(encoded)); }")
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        evaluate("if (window.embrPlayer) { window.embrPlayer.setMuted(\(muted ? "true" : "false")); }")
    }

    func teardown() {
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "embrPlayer")
        webView.loadHTMLString("", baseURL: nil)
        stateSubject.send(.idle)
        viewerGateSubject.send(false)
        MidgarLog.info("WebView teardown", category: .playback)
    }

    private func loadEmbed(channel: String) {
        var components = URLComponents(url: workerBaseURL.appendingPathComponent("embed"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "channel", value: channel),
            URLQueryItem(name: "muted", value: muted ? "true" : "false")
        ]
        guard let url = components?.url else {
            loadPlayerTwitchFallback(channel: channel)
            return
        }
        webView.load(URLRequest(url: url))
        MidgarLog.info("WebView embed channel=\(channel) url=\(url.absoluteString)", category: .playback)
    }

    private func loadPlayerTwitchFallback(channel: String) {
        var components = URLComponents(string: "https://player.twitch.tv/")
        components?.queryItems = [
            URLQueryItem(name: "channel", value: channel),
            URLQueryItem(name: "parent", value: parentHost),
            URLQueryItem(name: "autoplay", value: "true"),
            URLQueryItem(name: "muted", value: muted ? "true" : "false")
        ]
        guard let url = components?.url else {
            stateSubject.send(.error("Unable to build embed URL"))
            return
        }
        webView.load(URLRequest(url: url))
        MidgarLog.info("WebView player.twitch.tv fallback channel=\(channel)", category: .playback)
    }

    private func loadDirect(_ url: URL) {
        let html = directHLSHTML(url: url)
        webView.loadHTMLString(html, baseURL: workerBaseURL)
        MidgarLog.info("WebView direct HLS", category: .playback)
    }

    private func directHLSHTML(url: URL) -> String {
        """
        <!doctype html><html><head><meta name="viewport" content="initial-scale=1, maximum-scale=1, user-scalable=no">
        <style>html,body{margin:0;background:#000;height:100%}video{width:100%;height:100%;object-fit:contain}</style></head>
        <body><video id="v" autoplay playsinline\(muted ? " muted" : "") src="\(url.absoluteString)"></video>
        <script>
        var v=document.getElementById('v');
        v.muted=\(muted ? "true" : "false");
        function post(s){try{window.webkit.messageHandlers.embrPlayer.postMessage(s);}catch(e){}}
        window.embrPlayer={play:function(){v.play();},pause:function(){v.pause();},setMuted:function(m){v.muted=m;},setQuality:function(){}};
        v.addEventListener('playing',function(){post('playing');});
        v.addEventListener('pause',function(){post('paused');});
        v.addEventListener('waiting',function(){post('buffering');});
        v.addEventListener('ended',function(){post('ended');});
        v.addEventListener('error',function(){post('error');});
        </script></body></html>
        """
    }

    private func channelLogin(from url: URL) -> String? {
        let components = url.pathComponents.filter { $0 != "/" }
        guard let index = components.firstIndex(where: { $0 == "playback" }), index + 1 < components.count else {
            return nil
        }
        let candidate = components[index + 1]
        return candidate == "vod" ? nil : candidate
    }

    private func isAuto(_ quality: StreamQuality) -> Bool {
        quality.name.caseInsensitiveCompare("auto") == .orderedSame
    }

    private func evaluate(_ js: String) {
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
}

extension WebViewPlayer: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "embrPlayer", let body = message.body as? String else { return }
        hear(body)
    }

    /// Takes in what the page says of Twitch's player.
    func hear(_ word: String) {
        MidgarLog.info("WebView player state: \(word)", category: .playback)
        switch word {
        case "playing": playbackIntended ? stateSubject.send(.playing) : pause()
        case "paused": stateSubject.send(.paused)
        case "buffering": stateSubject.send(.buffering)
        case "ended": stateSubject.send(.ended)
        case "error": stateSubject.send(.error("Embed playback error"))
        case "gate:on": viewerGateSubject.send(true)
        case "gate:off": viewerGateSubject.send(false)
        default: break
        }
    }
}

@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

extension WebViewPlayer: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        stateSubject.send(.error(error.localizedDescription))
        MidgarLog.error("WebView navigation failed: \(error.localizedDescription)", category: .playback)
    }
}
