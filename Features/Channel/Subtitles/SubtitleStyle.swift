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

    /// Embr's own look, with every part the viewer has changed for captions everywhere in iOS (Settings › Accessibility
    /// › Subtitles & Captioning) in its place.
    static func system() -> SubtitleStyle {
        var style = SubtitleStyle()
        if let color = changed({ MACaptionAppearanceCopyForegroundColor($0, $1).takeRetainedValue() }) { style.text = UIColor(cgColor: color) }
        if let opacity = changed({ MACaptionAppearanceGetForegroundOpacity($0, $1) }) { style.text = style.text.withAlphaComponent(opacity) }
        let back = changed { MACaptionAppearanceCopyBackgroundColor($0, $1).takeRetainedValue() }
        let backOpacity = changed { MACaptionAppearanceGetBackgroundOpacity($0, $1) }
        if back != nil || backOpacity != nil {
            style.back = UIColor(cgColor: back ?? UIColor.black.cgColor).withAlphaComponent(backOpacity ?? standardBackOpacity)
        }
        let window = MACaptionAppearanceGetWindowOpacity(.user, nil)
        if window > 0, style.back.cgColor.alpha == 0 {
            style.back = UIColor(cgColor: MACaptionAppearanceCopyWindowColor(.user, nil).takeRetainedValue()).withAlphaComponent(window)
        }
        if let size = changed({ MACaptionAppearanceGetRelativeCharacterSize($0, $1) }) { style.size = min(max(size, 0.6), 2.2) }
        if let edge = changed({ MACaptionAppearanceGetTextEdgeStyle($0, $1) }) { style.edge = Edge(edge) }
        if let face = changed({ MACaptionAppearanceCopyFontDescriptorForStyle($0, $1, .default).takeRetainedValue() }) { style.face = face as UIFontDescriptor }
        return style
    }

    private static let standardBackOpacity: CGFloat = 0.6

    /// What the viewer set for one part of every caption, or nil while it is as iOS came or leaves the choice to the app.
    private static func changed<Value: Equatable>(_ read: (MACaptionAppearanceDomain, UnsafeMutablePointer<MACaptionAppearanceBehavior>?) -> Value) -> Value? {
        var behavior = MACaptionAppearanceBehavior.useValue
        let own = read(.user, &behavior)
        guard behavior == .useValue, own != read(.default, nil) else { return nil }
        return own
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
