import UIKit
import EmbrCore
import SDWebImage

final class MessageCell: UICollectionViewCell {
    static let reuseID = "MessageCell"

    private let textLabel = RoomyLabel()
    #if os(tvOS)
    private let textCanvas = LaidOutTextView()
    #endif
    private let replyPreview = ReplyPreviewView()
    private let highlightView = UIView()
    private let highlightBar = UIView()
    #if os(iOS)
    private let replyIcon = UIImageView()
    private var replyPan: UIPanGestureRecognizer!
    private var replyArmed = false
    #endif

    private var emoteViews: [SDAnimatedImageView] = []
    private var badgeViews: [UIImageView] = []
    private var emoteLoadTasks: [Task<Void, Never>] = []
    private var badgeLoadTasks: [Task<Void, Never>] = []
    private var registeredEmoteViews: [SDAnimatedImageView] = []

    private weak var animator: EmoteAnimator?
    /// How large a picture of each emote is drawn from; a shared picture of chat asks for more than a chat needs.
    var emoteScale = EmoteScale.x2
    /// Whether the line above a reply writes the name it quotes with an @, as chat does and a thread does not.
    var marksQuotedName = true
    private var laidOut: LaidOutMessage? { didSet { isPlaced = false } }
    private var isPlaced = false
    private(set) var message: ChatMessage?
    private var readingLight: CAGradientLayer?

    var onTapUser: ((ChatUser) -> Void)?
    /// Whether the author's name and the reply line open the card and the thread only on a press and hold, leaving a
    /// quick tap on them to the chat.
    var needsHold: () -> Bool = { false }
    var onTapEmote: ((Emote) -> Void)?
    var onTapLink: ((URL) -> Void)?
    var onSwipeReply: (() -> Void)?
    var onShowActions: (() -> Void)?
    /// Told when the line naming the message a reply answers is tapped, to open the thread.
    var onTapReplyLine: (() -> Void)?
    /// Told when the tick of a message the streamer read aloud is tapped.
    var onTapReadAloud: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.transform = CGAffineTransform(scaleX: 1, y: -1)

        highlightView.isHidden = true
        highlightView.layer.cornerRadius = ChatMetrics.cardRadius
        highlightView.layer.cornerCurve = .continuous
        highlightView.clipsToBounds = true
        contentView.addSubview(highlightView)
        highlightBar.isHidden = true
        highlightView.addSubview(highlightBar)

        textLabel.numberOfLines = 0
        textLabel.isUserInteractionEnabled = false
        contentView.addSubview(textLabel)
        #if os(tvOS)
        textLabel.isHidden = true
        contentView.addSubview(textCanvas)
        #endif

        replyPreview.isHidden = true
        contentView.addSubview(replyPreview)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        contentView.addGestureRecognizer(tap)

        #if os(iOS)
        setUpSwipeToReply()
        #endif

        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    /// Spoken text is put together only when VoiceOver asks, not for every cell a busy chat configures.
    override var accessibilityLabel: String? {
        get { message.map { Self.spokenText(for: $0, highlight: laidOut?.highlight) } }
        set {}
    }

    /// Built on demand because the owner assigns the callbacks after `configure`, and the
    /// set of actions depends on which of them it provided.
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { messageAccessibilityActions() }
        set {}
    }


    #if os(iOS)
    /// Drawn once and shared by every cell, since cells are made by the dozen as a busy chat fills the screen.
    private static let replyImage = UIImage(
        systemName: "arrowshape.turn.up.left.circle.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
    )
    private static let replyTravel: CGFloat = 72
    private static let replyThreshold: CGFloat = 52

    /// Swiping a message to the left drags it after the finger with a reply arrow growing in at the right edge; past
    /// the threshold the arrow fills with a tick, and letting go there starts the reply.
    private func setUpSwipeToReply() {
        replyIcon.image = Self.replyImage
        replyIcon.tintColor = Theme.secondaryText
        replyIcon.contentMode = .center
        replyIcon.alpha = 0
        replyIcon.transform = Self.iconTransform(progress: 0)
        insertSubview(replyIcon, belowSubview: contentView)
        replyPan = UIPanGestureRecognizer(target: self, action: #selector(handleReplyPan(_:)))
        replyPan.delegate = self
        contentView.addGestureRecognizer(replyPan)
    }

    /// The cell is flipped with the inverted chat, so the arrow is flipped back as it scales in.
    private static func iconTransform(progress: CGFloat) -> CGAffineTransform {
        let scale = 0.5 + 0.5 * min(1, progress)
        return CGAffineTransform(scaleX: scale, y: -scale)
    }

    private func setReplyOffset(_ offset: CGFloat) {
        contentView.transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -offset, ty: 0)
        let progress = offset / Self.replyThreshold
        replyIcon.alpha = min(1, progress * 1.4)
        replyIcon.transform = Self.iconTransform(progress: progress)
    }

    @objc private func handleReplyPan(_ recognizer: UIPanGestureRecognizer) {
        let dx = max(0, -recognizer.translation(in: self).x)
        switch recognizer.state {
        case .began:
            Haptics.prepareImpact(.light)
        case .changed:
            let offset = dx < Self.replyThreshold ? dx : Self.replyThreshold + (dx - Self.replyThreshold) * 0.35
            setReplyOffset(min(offset, Self.replyTravel))
            let armed = dx >= Self.replyThreshold
            if armed != replyArmed {
                replyArmed = armed
                replyIcon.tintColor = armed ? Theme.accent : Theme.secondaryText
                if armed { Haptics.impact(.light) }
            }
        case .ended, .cancelled, .failed:
            let fire = replyArmed && recognizer.state == .ended
            replyArmed = false
            let settle = {
                self.setReplyOffset(0)
            }
            if Motion.reduced {
                settle()
            } else {
                UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: settle)
            }
            replyIcon.tintColor = Theme.secondaryText
            if fire { onSwipeReply?() }
        default:
            break
        }
    }
    #endif

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        action(at: recognizer.location(in: contentView))?()
    }

    /// Whether a tap at this point of the cell's content does something of its own: opens the reply's thread, an
    /// emote, the author's card or a link. A tap anywhere else is the chat's.
    func acts(at point: CGPoint) -> Bool {
        action(at: point) != nil
    }

    /// Opens the author's card or the reply's thread when a press and hold lands on the name or the reply line, and
    /// says whether it did.
    func holdTarget(at point: CGPoint) -> Bool {
        guard needsHold(), let target = target(at: point), target.waitsForHold else { return false }
        target.run()
        return true
    }

    /// Whether a press here lands on the author's name or the reply line while they wait for a hold.
    func holdsTarget(at point: CGPoint) -> Bool {
        needsHold() && target(at: point)?.waitsForHold == true
    }

    private func action(at point: CGPoint) -> (() -> Void)? {
        guard let target = target(at: point), !(target.waitsForHold && needsHold()) else { return nil }
        return target.run
    }

    private func target(at point: CGPoint) -> (waitsForHold: Bool, run: () -> Void)? {
        guard let laidOut, let message else { return nil }
        if let onTapReplyLine, !replyPreview.isHidden, replyPreview.frame.insetBy(dx: 0, dy: -4).contains(point) {
            return (true, onTapReplyLine)
        }
        if let placement = laidOut.emotePlacements.first(where: { $0.frame.contains(point) }), let onTapEmote {
            return (false, { onTapEmote(placement.emote) })
        }
        guard laidOut.textWidth > 0 else { return nil }
        let local = CGPoint(x: point.x - laidOut.textOrigin.x, y: point.y - laidOut.textOrigin.y)
        guard local.x >= 0, local.y >= 0 else { return nil }
        let storage = NSTextStorage(attributedString: laidOut.attributedText)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: laidOut.textWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byWordWrapping
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)
        var fraction: CGFloat = 0
        let glyphIndex = manager.glyphIndex(for: local, in: container, fractionOfDistanceThroughGlyph: &fraction)
        let glyphBox = manager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
        guard glyphBox.insetBy(dx: -8, dy: -6).contains(local) else { return nil }
        let charIndex = manager.characterIndexForGlyph(at: glyphIndex)
        if NSLocationInRange(charIndex, laidOut.usernameRange), let onTapUser {
            return (true, { onTapUser(message.author) })
        }
        if let link = laidOut.links.first(where: { NSLocationInRange(charIndex, $0.range) }), let onTapLink {
            return (false, { onTapLink(link.url) })
        }
        if let range = laidOut.readAloudRange, NSLocationInRange(charIndex, range), let onTapReadAloud {
            return (false, onTapReadAloud)
        }
        return nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with laidOut: LaidOutMessage, message: ChatMessage, images: ImageLoading, animator: EmoteAnimator) {
        self.laidOut = laidOut
        self.message = message
        self.animator = animator

        applyCard(for: laidOut)

        if message.moderation == .visible {
            textLabel.attributedText = laidOut.attributedText
            contentView.alpha = 1
        } else {
            let muted = NSMutableAttributedString(attributedString: laidOut.attributedText)
            muted.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: muted.length))
            textLabel.attributedText = muted
            contentView.alpha = 0.4
        }

        #if os(tvOS)
        textCanvas.attributedText = textLabel.attributedText
        #endif

        if let reply = message.reply {
            replyPreview.isHidden = false
            replyPreview.configure(with: reply, marksName: marksQuotedName)
        } else {
            replyPreview.isHidden = true
        }

        configureEmotes(laidOut.emotePlacements, images: images, animator: animator)
        configureBadges(laidOut.badgePlacements, images: images)

        setNeedsLayout()
    }

    /// Whether this is what the cell draws now. Every layout of a message makes its text anew.
    func draws(_ laidOut: LaidOutMessage, of message: ChatMessage) -> Bool {
        self.laidOut?.attributedText === laidOut.attributedText && self.message?.id == message.id && self.message?.moderation == message.moderation
    }

    /// A tinted card behind rows that stand out: mentions and highlight words in the accent with its bar, channel
    /// notices in their own color with a bar of it, cheers, channel-point highlights and messages the streamer read
    /// aloud as a plain tint.
    private func applyCard(for laidOut: LaidOutMessage) {
        let fill: UIColor?
        let bar: UIColor?
        if laidOut.highlight != nil {
            fill = Theme.mentionBackground
            bar = Theme.accent
        } else if let notice = laidOut.notice {
            fill = Theme.noticeCard(notice)
            bar = Theme.noticeColor(notice)
        } else if laidOut.isCheer {
            fill = Theme.cheerHighlight
            bar = nil
        } else if laidOut.isHighlighted || laidOut.isAnnouncement || laidOut.readAloudRange != nil {
            fill = Theme.highlightedMessage
            bar = nil
        } else if let bubble = laidOut.bubble {
            fill = bubble
            bar = nil
        } else {
            fill = nil
            bar = nil
        }
        highlightView.isHidden = fill == nil
        highlightView.backgroundColor = fill
        highlightView.layer.cornerRadius = fill != nil && fill === laidOut.bubble ? ChatMetrics.bubbleRadius : ChatMetrics.cardRadius
        highlightBar.isHidden = bar == nil
        highlightBar.backgroundColor = bar
    }

    /// Lets a light run over the row's card from its first word to its last while the streamer reads the message.
    func light(for seconds: TimeInterval) {
        guard laidOut?.readAloudRange != nil, !Motion.reduced, bounds.width > 0 else { return }
        readingLight?.removeFromSuperlayer()
        let light = CAGradientLayer()
        let glow = Theme.accent.withAlphaComponent(0.55).cgColor, none = Theme.accent.withAlphaComponent(0).cgColor
        light.colors = [none, glow, none]
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.locations = [-0.6, -0.3, 0]
        light.frame = CGRect(x: 0, y: 0, width: bounds.width - ChatMetrics.cardInset * 2, height: bounds.height)
        highlightView.layer.insertSublayer(light, at: 0)
        readingLight = light
        let run = CABasicAnimation(keyPath: "locations")
        run.fromValue = [-0.6, -0.3, 0]
        run.toValue = [1, 1.3, 1.6]
        run.duration = min(max(seconds, 1.2), 12)
        run.timingFunction = CAMediaTimingFunction(name: .linear)
        light.add(run, forKey: "run")
    }

    /// What VoiceOver reads for a message: who wrote it and every word of it, with emotes
    /// spoken by their names (the text the sender typed) instead of skipped as images.
    private static func spokenText(for message: ChatMessage, highlight: ChatHighlighter.Reason?) -> String {
        var parts: [String] = []
        if let notice = message.notice {
            parts.append(notice.systemMessage)
        }
        if let reply = message.reply {
            parts.append(String(localized: "Replying to \(reply.parentDisplayName)"))
        }
        let text = message.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            let name = message.author.displayName
            parts.append(message.isAction ? "\(name) \(text)" : "\(name): \(text)")
        }
        switch highlight {
        case .mention: parts.append(String(localized: "Mentions you"))
        case .word, .user: parts.append(String(localized: "Highlighted"))
        case nil: break
        }
        if message.readAloud != nil { parts.append(String(localized: "The streamer read it aloud")) }
        switch message.moderation {
        case .visible: break
        case .deleted: parts.append(String(localized: "Message deleted"))
        case .timedOut: parts.append(String(localized: "Sender timed out"))
        case .banned: parts.append(String(localized: "Sender banned"))
        }
        return parts.joined(separator: ". ")
    }

    private func messageAccessibilityActions() -> [UIAccessibilityCustomAction] {
        var actions: [UIAccessibilityCustomAction] = []
        if let reply = onSwipeReply {
            actions.append(UIAccessibilityCustomAction(name: String(localized: "Reply")) { _ in
                reply()
                return true
            })
        }
        if let thread = onTapReplyLine, message?.reply != nil {
            actions.append(UIAccessibilityCustomAction(name: String(localized: "View Thread")) { _ in
                thread()
                return true
            })
        }
        if let show = onShowActions {
            actions.append(UIAccessibilityCustomAction(name: String(localized: "Message Actions")) { _ in
                show()
                return true
            })
        }
        if let open = onTapLink {
            for link in (laidOut?.links ?? []).prefix(3) {
                let name = link.url.host.map { String(localized: "Open \($0)") } ?? String(localized: "Open Link")
                actions.append(UIAccessibilityCustomAction(name: name) { _ in
                    open(link.url)
                    return true
                })
            }
        }
        return actions
    }

    /// Emote and badge images by URL, in front of the image cache: a busy chat configures dozens of cells a second
    /// showing the same few badges and emotes, and this lookup is the cheapest way to hand them over.
    private static let imageMemo: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    private static func cachedImage(_ url: URL, images: ImageLoading) -> UIImage? {
        if let memo = imageMemo.object(forKey: url as NSURL) { return memo }
        guard let image = images.cachedImage(for: url) else { return nil }
        remember(image, for: url)
        return image
    }

    private static func remember(_ image: UIImage, for url: URL) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        imageMemo.setObject(image, forKey: url as NSURL, cost: Int(pixels) * 4)
    }

    private static func setImage(_ image: UIImage?, on view: UIImageView) {
        if view.image !== image { view.image = image }
    }

    private func configureEmotes(_ placements: [LaidOutMessage.EmotePlacement], images: ImageLoading, animator: EmoteAnimator) {
        ensureEmoteViews(count: placements.count)
        let scale = emoteScale
        for (index, placement) in placements.enumerated() {
            let view = emoteViews[index]
            if view.isHidden { view.isHidden = false }
            let emote = placement.emote
            let url = emote.images.url(preferring: scale)
            if let url, let cached = Self.cachedImage(url, images: images) {
                Self.setImage(cached, on: view)
                if emote.isAnimated {
                    animator.register(view, url: url)
                    registeredEmoteViews.append(view)
                }
                continue
            }
            Self.setImage(nil, on: view)
            let task = Task { [weak self, weak view, weak animator] in
                let image = await images.emoteImage(for: emote, scale: scale)
                if let image, let url { Self.remember(image, for: url) }
                guard !Task.isCancelled, let view else { return }
                view.image = image
                guard emote.isAnimated, let animator else { return }
                if let url = emote.images.url(preferring: scale) {
                    animator.register(view, url: url)
                    self?.registeredEmoteViews.append(view)
                }
            }
            emoteLoadTasks.append(task)
        }
        for index in placements.count..<emoteViews.count where !emoteViews[index].isHidden {
            emoteViews[index].isHidden = true
            emoteViews[index].image = nil
        }
    }

    private func configureBadges(_ placements: [LaidOutMessage.BadgePlacement], images: ImageLoading) {
        ensureBadgeViews(count: placements.count)
        for (index, placement) in placements.enumerated() {
            let view = badgeViews[index]
            if view.isHidden { view.isHidden = false }
            let badge = placement.badge
            let url = badge.images.url(preferring: .x2)
            if let url, let cached = Self.cachedImage(url, images: images) {
                Self.setImage(cached, on: view)
                continue
            }
            Self.setImage(nil, on: view)
            let task = Task { [weak view] in
                let image = await images.badgeImage(for: badge, scale: .x2)
                if let image, let url { Self.remember(image, for: url) }
                guard !Task.isCancelled, let view else { return }
                view.image = image
            }
            badgeLoadTasks.append(task)
        }
        for index in placements.count..<badgeViews.count where !badgeViews[index].isHidden {
            badgeViews[index].isHidden = true
            badgeViews[index].image = nil
        }
    }

    private func ensureEmoteViews(count: Int) {
        while emoteViews.count < count {
            let view = SDAnimatedImageView()
            view.contentMode = .scaleAspectFit
            view.autoPlayAnimatedImage = false
            view.isUserInteractionEnabled = false
            contentView.addSubview(view)
            emoteViews.append(view)
        }
    }

    private func ensureBadgeViews(count: Int) {
        while badgeViews.count < count {
            let view = UIImageView()
            view.contentMode = .scaleAspectFit
            view.isUserInteractionEnabled = false
            contentView.addSubview(view)
            badgeViews.append(view)
        }
    }

    /// A row that comes into view while the keyboard carries the chat is laid out inside the keyboard's animation, where
    /// its words would open up from nothing, so what a row shows first is set in its place at once.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let laidOut else { return }
        guard !isPlaced else {
            place(laidOut)
            return
        }
        isPlaced = true
        UIView.performWithoutAnimation {
            place(laidOut)
            if !replyPreview.isHidden { replyPreview.layoutIfNeeded() }
        }
    }

    private func place(_ laidOut: LaidOutMessage) {
        highlightView.frame = bounds.insetBy(dx: ChatMetrics.cardInset, dy: laidOut.bubble == nil ? 1 : 2)
        highlightBar.frame = CGRect(x: 0, y: 0, width: ChatMetrics.cardBar, height: highlightView.bounds.height)
        #if os(iOS)
        let iconSide: CGFloat = 26
        replyIcon.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        replyIcon.center = CGPoint(x: bounds.width - ChatMetrics.edge - iconSide / 2, y: bounds.midY)
        #endif

        if !replyPreview.isHidden {
            replyPreview.frame = CGRect(
                x: ChatMetrics.edge,
                y: laidOut.rowInset - 2,
                width: bounds.width - ChatMetrics.edge * 2,
                height: laidOut.replyHeight
            )
        }

        let room = RoomyLabel.room
        textLabel.frame = CGRect(
            x: laidOut.textOrigin.x,
            y: laidOut.textOrigin.y,
            width: bounds.width - laidOut.textOrigin.x - ChatMetrics.edge,
            height: laidOut.height - laidOut.textOrigin.y - laidOut.rowInset
        ).insetBy(dx: -room, dy: -room)
        #if os(tvOS)
        textCanvas.textInset = room
        textCanvas.frame = CGRect(
            origin: textLabel.frame.origin,
            size: CGSize(width: laidOut.textWidth + room * 2, height: textLabel.frame.height)
        )
        #endif

        for (index, placement) in laidOut.emotePlacements.enumerated() where index < emoteViews.count {
            emoteViews[index].frame = placement.frame
        }
        for (index, placement) in laidOut.badgePlacements.enumerated() where index < badgeViews.count {
            badgeViews[index].frame = placement.frame
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        for task in emoteLoadTasks { task.cancel() }
        for task in badgeLoadTasks { task.cancel() }
        emoteLoadTasks.removeAll(keepingCapacity: true)
        badgeLoadTasks.removeAll(keepingCapacity: true)

        for view in registeredEmoteViews { animator?.unregister(view) }
        registeredEmoteViews.removeAll(keepingCapacity: true)
        contentView.alpha = 1
        #if os(iOS)
        replyIcon.alpha = 0
        replyArmed = false
        #endif
        laidOut = nil
        message = nil
        animator = nil
        onTapUser = nil
        needsHold = { false }
        onTapEmote = nil
        onTapLink = nil
        onSwipeReply = nil
        onShowActions = nil
        onTapReplyLine = nil
        onTapReadAloud = nil
        readingLight?.removeFromSuperlayer()
        readingLight = nil
        contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
    }
}

/// The message text, drawn inset by `room` inside a slightly larger frame, so a supporter's glowing name has space for
/// its light instead of being cut flat at the edges of the text.
final class RoomyLabel: UILabel {
    static let room: CGFloat = 8

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: Self.room, dy: Self.room))
    }
}

#if os(iOS)
extension MessageCell: UIGestureRecognizerDelegate {
    /// Only a leftward, mostly horizontal drag on a message that can be replied to; vertical drags stay with the chat,
    /// and a rightward drag from the edge stays with going back.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === replyPan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        guard onSwipeReply != nil else { return false }
        let velocity = replyPan.velocity(in: self)
        return velocity.x < 0 && abs(velocity.x) > abs(velocity.y) * 1.6
    }
}
#endif
