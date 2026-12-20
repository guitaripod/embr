import UIKit
import EmbrCore

extension ChatStyle.Ink {
    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: 1)
    }

    /// The color resolved for the given appearance, without its alpha.
    init(_ color: UIColor, traits: UITraitCollection = .current) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(red: red, green: green, blue: blue)
    }
}

extension ChatStyle {
    /// The chat font the style asks for; nil leaves the app's own.
    var chatFont: SupporterChatFont? {
        typeface == .standard ? nil : SupporterChatFont(rawValue: typeface.rawValue)
    }

    /// The appearance the chat is drawn in on the style's page; unspecified on the app's own.
    var interfaceStyle: UIUserInterfaceStyle {
        switch isDark {
        case true?: .dark
        case false?: .light
        case nil: .unspecified
        }
    }
}

/// A chat style's colors as chat layout draws them, worked out once per layout rather than once per message.
struct StyleInk {
    let text: UIColor?
    let accent: UIColor?
    let link: UIColor?
    let bubble: UIColor?
    private let style: ChatStyle?

    private static let linkBlue = ChatStyle.Ink(0x6699FF)

    init(_ style: ChatStyle?) {
        self.style = style
        guard let style else {
            text = nil
            accent = nil
            link = nil
            bubble = nil
            return
        }
        text = style.readableText?.uiColor
        if style.middle != nil {
            accent = style.accent.flatMap(style.readableName)?.uiColor
            link = style.readableName(Self.linkBlue)?.uiColor
            bubble = style.bubbleInk?.uiColor
        } else {
            accent = style.accent.map { Theme.readableNameColor($0.uiColor) }
            link = nil
            bubble = style.bubbles ? Theme.surface : nil
        }
    }

    /// The author's name color in the style: a supporter's flame color when they show it, their palette color, or
    /// their Twitch color, each kept readable on the style's page. Nil leaves the name to chat's usual rule.
    func name(for author: ChatUser, supporter: SupporterDirectory.Look?, style nameStyle: SupporterAPI.NameStyle?) -> UIColor? {
        guard let style else { return nil }
        if let supporter, let nameStyle, nameStyle != .twitch {
            return style.readableName(ChatStyle.Ink(supporter.color.color))?.uiColor
        }
        let id = author.id.isEmpty ? author.login : author.id
        if style.middle != nil {
            return style.nameInk(for: id, twitch: author.color)?.uiColor
        }
        return style.paletteInk(for: id).map { Theme.readableNameColor($0.uiColor) }
    }
}
