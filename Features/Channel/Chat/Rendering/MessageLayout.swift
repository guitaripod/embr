import UIKit
import EmbrCore

protocol MessageLayoutSettings {
    var chatShowsTimestamps: Bool { get }
    var chatMessageFontSize: CGFloat { get }
    var chatPreferredEmoteScale: EmoteScale { get }
    var chatLineSpacing: CGFloat { get }
    var chatMessageFont: SupporterChatFont { get }
    var chatShowsSupporterNameEffects: Bool { get }
}

struct MessageLayout {
    /// A supporter look drawn for one author in place of the directory's, with its chat font: what the supporter
    /// screen shows someone trying the looks on.
    struct Preview {
        let authorID: String
        let look: SupporterDirectory.Look
        let font: SupporterChatFont
    }

    private let width: CGFloat
    private let catalog: EmoteCatalog
    private let badges: BadgeCatalog
    private let showsTimestamps: Bool
    private let font: UIFont
    private let usernameFont: UIFont
    private let timestampFont: UIFont
    private let emoteScale: EmoteScale
    private let lineSpacing: CGFloat
    private let highlighter: ChatHighlighter
    private let showsSupporterNameEffects: Bool
    private let preview: Preview?
    private let style: ChatStyle?
    private let ink: StyleInk
    /// The name stands on a line of its own over the words, which all begin at the same edge however many badges
    /// somebody wears: how a thread is read.
    private let stacksName: Bool

    private let horizontalInset = ChatMetrics.edge
    private let verticalInset: CGFloat
    private let badgeSpacing: CGFloat = 3
    private let emoteSidePadding: CGFloat = 1
    private let replyLineHeight: CGFloat = 16

    init(width: CGFloat, settings: Settings, catalog: EmoteCatalog, badges: BadgeCatalog, currentUserLogin: String? = nil, preview: Preview? = nil, style: ChatStyle? = nil, stacksName: Bool = false) {
        let resolved: MessageLayoutSettings = settings
        let fontSize = max(10, (resolved.chatMessageFontSize * CGFloat(style?.textScale ?? 1)).rounded())
        self.width = width
        self.catalog = catalog
        self.badges = badges
        self.showsTimestamps = resolved.chatShowsTimestamps
        self.emoteScale = resolved.chatPreferredEmoteScale
        self.lineSpacing = Self.lineSpacing(resolved.chatLineSpacing, density: style?.density)
        self.verticalInset = Self.rowInset(for: style)
        self.style = style
        self.stacksName = stacksName
        self.ink = StyleInk(style)
        self.highlighter = settings.makeHighlighter(login: currentUserLogin)
        self.showsSupporterNameEffects = preview != nil || resolved.chatShowsSupporterNameEffects
        self.preview = preview
        let typeface = preview?.font ?? style?.chatFont ?? resolved.chatMessageFont
        self.font = typeface.font(ofSize: fontSize)
        self.usernameFont = typeface.font(ofSize: fontSize, weight: .bold)
        self.timestampFont = .monospacedDigitSystemFont(ofSize: fontSize - 2, weight: .regular)
    }

    func layout(_ message: ChatMessage) -> LaidOutMessage {
        let availableWidth = max(1, width - horizontalInset * 2)
        let replyHeight = message.reply != nil ? replyLineHeight + 2 : 0

        var resolvedBadges = badges.resolve(message: message)
        let supporter = preview?.authorID == message.author.id ? preview?.look : SupporterDirectory.shared.look(for: message.author.id)
        if let supporter {
            resolvedBadges.append(supporter.badge)
        }
        let badgeBox = lineHeight
        let badgePrefixWidth = resolvedBadges.isEmpty
            ? 0
            : CGFloat(resolvedBadges.count) * (badgeBox + badgeSpacing)

        let attributed = NSMutableAttributedString()
        var usernameRange = NSRange(location: 0, length: 0)

        if let notice = message.notice {
            attributed.append(NSAttributedString(string: noticeSymbol(notice.kind) + " " + notice.systemMessage, attributes: [
                .font: usernameFont,
                .foregroundColor: Theme.noticeColor(notice.kind),
            ]))
            if !message.fragments.isEmpty {
                attributed.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            }
        }

        let stacks = stacksName && message.notice == nil
        if showsTimestamps, !stacks {
            let stamp = Self.timestampString(message.timestamp)
            attributed.append(NSAttributedString(string: stamp + " ", attributes: [
                .font: timestampFont,
                .foregroundColor: Theme.secondaryText,
            ]))
        }

        let showsAuthorLine = message.notice == nil || !message.fragments.isEmpty
        let nameStyle = showsSupporterNameEffects ? supporter?.nameStyle : nil
        let usernameColor = ink.name(for: message.author, supporter: supporter, style: nameStyle)
            ?? Self.usernameColor(message.author.color, supporter: supporter, style: nameStyle)
        if showsAuthorLine {
            let usernameStart = attributed.length
            let separator = message.isAction ? " " : (style?.separator.text ?? ": ")
            var nameAttributes: [NSAttributedString.Key: Any] = [
                .font: usernameFont,
                .foregroundColor: usernameColor,
            ]
            if nameStyle == .glow, let supporter {
                nameAttributes[.shadow] = Self.glow(supporter.color.color, fontSize: font.pointSize)
            } else if style?.nameGlow == true {
                nameAttributes[.shadow] = Self.glow(usernameColor, fontSize: font.pointSize)
            }
            attributed.append(NSAttributedString(string: message.author.displayName, attributes: nameAttributes))
            usernameRange = NSRange(location: usernameStart, length: attributed.length - usernameStart)
            if stacks {
                attributed.append(endOfNameLine(message.timestamp))
            } else {
                attributed.append(NSAttributedString(string: separator, attributes: [
                    .font: usernameFont,
                    .foregroundColor: usernameColor,
                ]))
            }
        }

        let bodyColor = message.isAction ? usernameColor : (ink.text ?? Theme.primaryText)
        let cheerBits = message.bits ?? 0
        if cheerBits > 0 {
            attributed.append(NSAttributedString(string: "✦ \(ShortNumber.text(cheerBits)) ", attributes: [
                .font: usernameFont,
                .foregroundColor: Theme.cheerColor(forBits: cheerBits),
            ]))
        }
        let tokens = MessageTokenizer.tokens(for: message, catalog: catalog)
        var emoteTokens: [(emote: Emote, attributedIndex: Int)] = []
        var links: [LaidOutMessage.LinkSpan] = []

        for token in tokens {
            switch token {
            case .text(let value):
                attributed.append(NSAttributedString(string: value, attributes: [
                    .font: font,
                    .foregroundColor: bodyColor,
                ]))
            case .mention(let ref):
                attributed.append(NSAttributedString(string: "@\(ref.displayName)", attributes: [
                    .font: usernameFont,
                    .foregroundColor: ink.accent ?? Theme.accent,
                ]))
            case .link(let url, let raw):
                let start = attributed.length
                attributed.append(NSAttributedString(string: raw, attributes: [
                    .font: font,
                    .foregroundColor: ink.link ?? Theme.link,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                ]))
                links.append(.init(range: NSRange(location: start, length: attributed.length - start), url: url))
            case .cheermote(let ref):
                attributed.append(NSAttributedString(string: ref.text, attributes: [
                    .font: usernameFont,
                    .foregroundColor: Theme.cheerColor(forBits: ref.bits),
                ]))
            case .emote(let emote):
                let index = attributed.length
                emoteTokens.append((emote, index))
                attributed.append(emotePlaceholder(for: emote))
            }
        }

        var readAloudRange: NSRange?
        if let reading = message.readAloud {
            let mark = readAloudMark(reading.mark, after: attributed)
            readAloudRange = NSRange(location: attributed.length, length: mark.length)
            attributed.append(mark)
        }

        if let translation = message.translation {
            attributed.append(translationLine(translation))
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        attributed.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: attributed.length))

        if stacks {
            indentNameLine(of: attributed, by: badgePrefixWidth, like: paragraph)
        }

        let textIndent = stacks ? 0 : badgePrefixWidth
        let textOriginX = horizontalInset + textIndent
        let textWidth = max(1, availableWidth - textIndent)
        let textOriginY = verticalInset + replyHeight

        let (textHeight, emotePlacements) = layoutText(
            attributed: attributed,
            emoteTokens: emoteTokens,
            textWidth: textWidth,
            originX: textOriginX,
            originY: textOriginY
        )

        let badgePlacements = resolveBadgePlacements(
            resolvedBadges,
            box: badgeBox,
            originY: textOriginY
        )

        let totalHeight = max(textHeight, lineHeight) + verticalInset * 2 + replyHeight
        let isHighlighted = message.messageType == .channelPointsHighlighted

        return LaidOutMessage(
            height: ceil(totalHeight),
            width: width,
            attributedText: attributed,
            textOrigin: CGPoint(x: textOriginX, y: textOriginY),
            emotePlacements: emotePlacements,
            badgePlacements: badgePlacements,
            usernameRange: usernameRange,
            links: links,
            textWidth: textWidth,
            replyHeight: replyHeight,
            isHighlighted: isHighlighted,
            highlight: highlighter.reason(for: message),
            isAnnouncement: message.notice?.kind == .announcement,
            isCheer: cheerBits > 0,
            readAloudRange: readAloudRange,
            notice: message.notice.map(\.kind).flatMap { $0 == .moderation ? nil : $0 },
            bubble: ink.bubble,
            accent: ink.accent,
            rowInset: verticalInset
        )
    }

    /// What follows a name on a line of its own: when it was said, for a viewer who has times on, and the line's end.
    private func endOfNameLine(_ date: Date) -> NSAttributedString {
        let stamp = showsTimestamps ? "  " + Self.timestampString(date) : ""
        return NSAttributedString(string: stamp + "\n", attributes: [
            .font: timestampFont,
            .foregroundColor: Theme.secondaryText,
        ])
    }

    /// Moves the name's own line behind the badges, which stand at the edge the words begin at.
    private func indentNameLine(of text: NSMutableAttributedString, by indent: CGFloat, like paragraph: NSParagraphStyle) {
        guard let line = paragraph.mutableCopy() as? NSMutableParagraphStyle else { return }
        line.firstLineHeadIndent = indent
        line.headIndent = indent
        line.paragraphSpacing = 1
        text.addAttribute(.paragraphStyle, value: line, range: (text.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)))
    }

    /// The translation under a message: a new line led by an arrow, in the secondary color, so it reads as the app's
    /// rendering and never as something the chatter wrote. Plain text only: an image attachment measures differently
    /// in the label that draws the row than in the TextKit layout that sized it, and the line would be cut.
    private func translationLine(_ translation: String) -> NSAttributedString {
        let line = NSMutableAttributedString(string: "\n", attributes: [.font: font])
        line.append(NSAttributedString(string: "↳ " + translation, attributes: [
            .font: translationFont,
            .foregroundColor: Theme.secondaryText,
        ]))
        return line
    }

    /// The tick at the end of a message the streamer read aloud, or the sign the viewer picked for it, in the accent and
    /// smaller than the message, so it reads as the app's word and not the chatter's. Plain text, for the reason the
    /// translation is.
    private func readAloudMark(_ mark: SubtitleLook.Mark, after text: NSAttributedString) -> NSAttributedString {
        let gap = text.string.hasSuffix(" ") ? " " : "  "
        return NSAttributedString(string: gap + mark.text + "\u{00A0}" + Self.readAloud, attributes: [
            .font: usernameFont.withSize(max(11, font.pointSize - 2)),
            .foregroundColor: ink.accent ?? Theme.accentOnRow(),
        ])
    }

    private static let readAloud = String(localized: "Read aloud", comment: "The mark after a chat message the streamer read out loud on the stream").unbroken

    private var translationFont: UIFont {
        font.withSize(max(11, font.pointSize - 1))
    }

    /// The author's name color: their Twitch color, or a supporter's flame color when they picked it and this viewer
    /// shows supporters' name effects.
    private static func usernameColor(_ twitch: ChatColor?, supporter: SupporterDirectory.Look?, style: SupporterAPI.NameStyle?) -> UIColor {
        guard let supporter, let style, style != .twitch else { return Theme.readableUsernameColor(twitch) }
        return Theme.readableNameColor(supporter.color.color)
    }

    /// The space between lines of one message: none when compact, a little more when roomy.
    private static func lineSpacing(_ base: CGFloat, density: ChatStyle.Density?) -> CGFloat {
        switch density {
        case .compact: 0
        case .roomy: base + 3
        case .standard, nil: base
        }
    }

    /// The space above and below each message, with room between bubbles when the style draws them.
    private static func rowInset(for style: ChatStyle?) -> CGFloat {
        let base: CGFloat = switch style?.density {
        case .compact: 2
        case .roomy: 7
        case .standard, nil: ChatMetrics.rowVertical
        }
        return base + (style?.bubbles == true ? 3 : 0)
    }

    /// The soft light around a glowing supporter name, scaled with the chat text.
    private static func glow(_ color: UIColor, fontSize: CGFloat) -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = color.withAlphaComponent(0.85)
        shadow.shadowBlurRadius = max(3, fontSize * 0.42)
        shadow.shadowOffset = .zero
        return shadow
    }

    private func noticeSymbol(_ kind: NoticeKind) -> String {
        switch kind {
        case .sub, .resub, .subGift, .communitySubGift, .giftPaidUpgrade, .primePaidUpgrade:
            return "★"
        case .raid, .unraid:
            return "⚑"
        case .announcement:
            return "📣"
        case .payItForward, .charityDonation, .bitsBadgeTier:
            return "✦"
        case .moderation:
            return "⛨"
        case .other:
            return "✦"
        }
    }

    private var lineHeight: CGFloat {
        ceil(font.lineHeight)
    }

    private func emoteBox(for emote: Emote) -> CGSize {
        let height = lineHeight * 1.4
        let width = max(height, height * CGFloat(emote.aspectRatio))
        return CGSize(width: ceil(width) + emoteSidePadding * 2, height: ceil(height))
    }

    private func emotePlaceholder(for emote: Emote) -> NSAttributedString {
        let attachment = NSTextAttachment()
        let box = emoteBox(for: emote)
        let descent = (box.height - font.ascender + font.descender) / 2
        attachment.bounds = CGRect(x: 0, y: font.descender - descent, width: box.width, height: box.height)
        attachment.image = Self.transparentAttachmentImage
        return NSAttributedString(attachment: attachment)
    }

    /// A 1pt clear image so the layout-only emote spacer reserves its bounds without
    /// TextKit drawing the "missing attachment" document glyph; the real emote is
    /// painted by an overlaid `SDAnimatedImageView` in `MessageCell`.
    private static let transparentAttachmentImage: UIImage = {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in }
    }()

    private func layoutText(
        attributed: NSAttributedString,
        emoteTokens: [(emote: Emote, attributedIndex: Int)],
        textWidth: CGFloat,
        originX: CGFloat,
        originY: CGFloat
    ) -> (height: CGFloat, emotePlacements: [LaidOutMessage.EmotePlacement]) {
        let layoutManager = NSLayoutManager()
        let textStorage = NSTextStorage(attributedString: attributed)
        let textContainer = NSTextContainer(size: CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        textContainer.lineBreakMode = .byWordWrapping
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: textContainer)

        let height = ceil(layoutManager.usedRect(for: textContainer).height)

        guard !emoteTokens.isEmpty else { return (height, []) }

        var placements: [LaidOutMessage.EmotePlacement] = []
        var lastNonZeroFrame: CGRect?

        for token in emoteTokens {
            let glyphRange = layoutManager.glyphRange(
                forCharacterRange: NSRange(location: token.attributedIndex, length: 1),
                actualCharacterRange: nil
            )
            var rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            rect.origin.x += originX + emoteSidePadding
            rect.origin.y += originY
            rect.size.width -= emoteSidePadding * 2

            if token.emote.isZeroWidth, let base = lastNonZeroFrame {
                let centered = CGRect(
                    x: base.midX - rect.width / 2,
                    y: base.midY - rect.height / 2,
                    width: rect.width,
                    height: rect.height
                )
                placements.append(.init(emote: token.emote, frame: centered))
            } else {
                placements.append(.init(emote: token.emote, frame: rect))
                lastNonZeroFrame = rect
            }
        }

        return (height, placements)
    }

    private func resolveBadgePlacements(
        _ badges: [Badge],
        box: CGFloat,
        originY: CGFloat
    ) -> [LaidOutMessage.BadgePlacement] {
        guard !badges.isEmpty else { return [] }
        var placements: [LaidOutMessage.BadgePlacement] = []
        var x = horizontalInset
        let baselineOffset = (lineHeight - box) / 2
        for badge in badges {
            let frame = CGRect(x: x, y: originY + baselineOffset, width: box, height: box)
            placements.append(.init(badge: badge, frame: frame))
            x += box + badgeSpacing
        }
        return placements
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func timestampString(_ date: Date) -> String {
        timestampFormatter.string(from: date)
    }
}
