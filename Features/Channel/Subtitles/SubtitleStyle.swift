import EmbrCore
import MediaAccessibility
import UIKit

/// How subtitles are drawn on a picture.
struct SubtitleStyle: Equatable {
    enum Edge: Equatable {
        case none
        case shadow
        case outline
        case raised
        case depressed
    }

    enum Pace: Equatable {
        /// The page stands whole from its first word on.
        case whole
        /// Words light up as they are said.
        case words
    }

    /// The typeface; nil is the system's own.
    var face: UIFontDescriptor?
    var weight: UIFont.Weight = .semibold
    var text: UIColor = .white
    /// The words already said, at the pace of words; nil dims the ones to come instead.
    var said: UIColor?
    /// Behind the words.
    var back: UIColor = UIColor.black.withAlphaComponent(0.6)
    /// How round the back's corners are, in type sizes.
    var corner: CGFloat = 0.36
    /// Whether the newest page is a speech bubble, with a tail under it.
    var hasTail = false
    var edge = Edge.none
    var edgeColor: UIColor = .black
    var glow: UIColor?
    var size: CGFloat = 1
    var pace = Pace.whole

    func font(of points: CGFloat) -> UIFont {
        guard let face else { return .systemFont(ofSize: points, weight: weight) }
        return UIFont(descriptor: face, size: points)
    }
}

extension SubtitleStyle {
    /// A look the viewer keeps or tries on, at the size they gave every caption in iOS.
    static func dressed(in look: SubtitleLook) -> SubtitleStyle {
        let system = SubtitleStyle.system()
        guard !look.hasStandardWords else { return system }
        var style = SubtitleStyle()
        style.size = system.size
        if let font = SupporterChatFont(rawValue: look.typeface.rawValue), font != .standard {
            style.face = font.font(ofSize: 17, weight: .semibold).fontDescriptor
        }
        style.text = look.readableText.uiColor
        style.said = look.readableSaid?.uiColor
        style.back = look.backing == .none ? .clear : look.back.uiColor.withAlphaComponent(look.strength)
        if look.backing == .bubble {
            style.corner = 0.95
            style.hasTail = true
        }
        style.edge = switch look.edge {
        case .none: .none
        case .outline: .outline
        case .shadow: .shadow
        }
        style.edgeColor = look.edgeInk.uiColor
        style.glow = look.glow?.uiColor
        style.pace = look.followsWords ? .words : .whole
        return style
    }

    /// The style the viewer picked for captions everywhere in iOS (Settings › Accessibility › Subtitles & Captioning).
    static func system() -> SubtitleStyle {
        SubtitleStyle(CaptionAppearance(.user), asIOSCame: CaptionAppearance(.default))
    }

    /// Embr's own look, with every part in which `captions` are not as iOS came in its place.
    init(_ captions: CaptionAppearance, asIOSCame standard: CaptionAppearance) {
        self.init()
        if captions.text != standard.text { text = captions.text }
        if captions.card != standard.card { back = captions.card }
        if captions.rounding != standard.rounding, standard.rounding > 0 { corner *= captions.rounding / standard.rounding }
        if captions.size != standard.size { size = min(max(captions.size, 0.6), 2.2) }
        if captions.edge != standard.edge { edge = captions.edge }
        if !captions.isInSystemFace { face = captions.face }
    }
}

/// How iOS draws captions. A style may leave a part to videos that bring their own, which counts for Embr like any other:
/// its subtitles bring none.
struct CaptionAppearance {
    var text = UIColor.white
    /// Behind the words: their own background, or the window around it where they have none.
    var card = UIColor.black.withAlphaComponent(0.5)
    /// How round the card's corners are, in points.
    var rounding: CGFloat = 8
    var size: CGFloat = 1
    var edge = SubtitleStyle.Edge.none
    var face = UIFont.systemFont(ofSize: 17, weight: .medium).fontDescriptor

    var isInSystemFace: Bool { UIFont(descriptor: face, size: 17).familyName == UIFont.systemFont(ofSize: 17).familyName }
}

extension CaptionAppearance {
    init(_ domain: MACaptionAppearanceDomain) {
        let words = UIColor(cgColor: MACaptionAppearanceCopyForegroundColor(domain, nil).takeRetainedValue())
        text = words.withAlphaComponent(MACaptionAppearanceGetForegroundOpacity(domain, nil))
        let back = UIColor(cgColor: MACaptionAppearanceCopyBackgroundColor(domain, nil).takeRetainedValue())
        let window = UIColor(cgColor: MACaptionAppearanceCopyWindowColor(domain, nil).takeRetainedValue())
        let backOpacity = MACaptionAppearanceGetBackgroundOpacity(domain, nil)
        card = backOpacity > 0 ? back.withAlphaComponent(backOpacity) : window.withAlphaComponent(MACaptionAppearanceGetWindowOpacity(domain, nil))
        rounding = MACaptionAppearanceGetWindowRoundedCornerRadius(domain, nil)
        size = MACaptionAppearanceGetRelativeCharacterSize(domain, nil)
        edge = SubtitleStyle.Edge(MACaptionAppearanceGetTextEdgeStyle(domain, nil))
        face = MACaptionAppearanceCopyFontDescriptorForStyle(domain, nil, .default).takeRetainedValue() as UIFontDescriptor
    }
}

private extension SubtitleStyle.Edge {
    init(_ style: MACaptionAppearanceTextEdgeStyle) {
        switch style {
        case .raised: self = .raised
        case .depressed: self = .depressed
        case .uniform: self = .outline
        case .dropShadow: self = .shadow
        default: self = .none
        }
    }
}
