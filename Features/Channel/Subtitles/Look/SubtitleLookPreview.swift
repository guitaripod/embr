import EmbrCore
import UIKit

/// A subtitle look at work, for Settings, where no stream is behind the sheet: invented lines run over a picture at the
/// size they have on a phone held upright.
final class SubtitleLookPreview: UIView {
    private let scene = SubtitleScene()
    private let subtitles = SubtitleView()
    private let ledger = SubtitleLookPreview.samples()
    private var stage = SubtitleStage()
    private var style = SubtitleStyle.system()
    private var scale = 1.0
    private var atTop = false
    private var clock: Timer?
    private var began = CACurrentMediaTime()

    private static let picture: CGFloat = 136
    /// The picture of a phone held upright, whose type size this has.
    private static let phonePicture: CGFloat = 220
    private static let tick: TimeInterval = 0.1
    /// Where a preview that must not move stands: with half of its first line said.
    private static let stillMoment = 1.4

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        clipsToBounds = true
        for part in [scene, subtitles] { addSubview(part) }
        isAccessibilityElement = true
        accessibilityTraits = .image
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ look: SubtitleLook, scale: Double, atTop: Bool) {
        self.scale = scale
        self.atTop = atTop
        style = .dressed(in: look)
        stage.removeAll()
        accessibilityLabel = String(localized: "Subtitle preview: \(look.title)")
        drawLine()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.picture)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scene.frame = bounds
        stage.removeAll()
        drawLine()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        clock?.invalidate()
        clock = nil
        guard window != nil, !Motion.reduced else { return }
        began = CACurrentMediaTime()
        let timer = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.drawLine() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    private func drawLine() {
        guard bounds.width > 0, let end = ledger.lines.last?.to else { return }
        let time = Motion.reduced ? Self.stillMoment : (CACurrentMediaTime() - began).truncatingRemainder(dividingBy: end + 0.8)
        let points = min(SubtitleController.typeSize(on: Self.phonePicture, style: style) * scale, SubtitleRoom.largestType(in: bounds.width))
        let font = style.font(of: points)
        let typesetter = SubtitleTypesetter(width: min(bounds.width - points * 2, points * 24).rounded(.down), rows: 2) {
            ($0 as NSString).size(withAttributes: [.font: font]).width
        }
        let painter = SubtitlePainter(blocks: stage.blocks(of: ledger, at: time, setting: typesetter, rowLimit: 2) { $0.spoken }, style: style, points: points)
        let size = painter.size, inset = 7 - painter.bleed
        subtitles.frame = CGRect(
            x: (bounds.midX - size.width / 2).rounded(), y: (atTop ? inset : Self.picture - inset - size.height).rounded(),
            width: size.width, height: size.height
        )
        subtitles.show(painter)
    }

    private static func samples() -> SpokenLedger {
        var ledger = SpokenLedger(), at = 0.0
        let lines = [
            String(localized: "Okay chat, one more round and then I'm really going to bed.", comment: "What an invented streamer says, in a preview of subtitles"),
            String(localized: "No way. Did you see that?", comment: "What an invented streamer says, in a preview of subtitles"),
            String(localized: "Thank you so much for being here tonight.", comment: "What an invented streamer says, in a preview of subtitles"),
        ]
        for line in lines {
            let seconds = SpokenLine(id: 0, from: 0, to: 0, spoken: line, translation: nil).readingTime(in: nil)
            ledger.add(from: at, to: at + seconds, spoken: line, translation: nil)
            at += seconds + 0.5
        }
        return ledger
    }
}
