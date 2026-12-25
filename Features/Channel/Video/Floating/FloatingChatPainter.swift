import Combine
import EmbrCore
import SDWebImage
import UIKit

/// A chat that can go along with its stream into picture in picture.
@MainActor
protocol FloatingChatSource: AnyObject {
    /// Told when messages came, changed or went, and when their emotes and badges are known.
    var floatingChanges: AnyPublisher<Void, Never> { get }
    /// Its newest messages, oldest first, also while the viewer reads further up.
    func floatingMessages(_ count: Int) async -> [ChatMessage]
    var floatingLook: FloatingChatLook { get }
}

struct FloatingChatLook {
    /// The appearance and theme the chat has on its page.
    let traits: UITraitCollection
    let catalog: EmoteCatalog
    let badges: BadgeCatalog
    let login: String?
}

/// Draws the newest messages of a chat for picture in picture, each time something came, at most four times a second.
@MainActor
final class FloatingChatPainter {
    /// Where the chat goes: its size in pixels, and how many of them the window shows a point with.
    struct Place: Equatable {
        let width: Int
        let height: Int
        let scale: CGFloat
    }

    /// What the drawing has cost since it was last asked, for the log.
    struct Tally {
        var pictures = 0
        var seconds = 0.0
        var worst = 0.0
    }

    /// The least time between two pictures, a little more than new rows take to move up.
    private static let pause = FloatingCompositor.scrollTime + 0.03
    /// Room at the sides and the foot, in points of the window, whose round corners would cut the lowest letters.
    private static let side: CGFloat = 2
    private static let foot: CGFloat = 5
    private static let mostReelBytes = 12 * 1024 * 1024
    private static let memo: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 200
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    private struct Row {
        let message: ChatMessage
        let laidOut: LaidOutMessage
        let y: CGFloat
    }

    private struct Reel {
        let reel: EmoteReel
        var usedAt: Int
    }

    private weak var source: FloatingChatSource?
    private let images: ImageLoading
    private let store: SettingsStore
    private let show: (FloatingCompositor.Strip) -> Void
    /// The appearance when the picture left its page: iOS turns that of an app out of sight back and forth for its snapshots.
    private let traits: UITraitCollection
    private var changes: AnyCancellable?
    private var painting: Task<Void, Never>?
    private var isDue = false
    private var place: Place?
    private var newest: String?
    private var loading: Set<URL> = []
    private var reels: [String: Reel] = [:]
    private var pictures = 0
    private(set) var tally = Tally()

    init(source: FloatingChatSource, images: ImageLoading, store: SettingsStore = .shared, show: @escaping (FloatingCompositor.Strip) -> Void) {
        self.source = source
        self.images = images
        self.store = store
        self.show = show
        traits = source.floatingLook.traits
        changes = source.floatingChanges
            .merge(with: store.changes.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
    }

    func stop() {
        changes = nil
        painting?.cancel()
        painting = nil
    }

    func move(to place: Place) {
        guard place != self.place else { return }
        self.place = place
        newest = nil
        reels = [:]
        refresh()
    }

    func readTally() -> Tally {
        defer { tally = Tally() }
        return tally
    }

    private func refresh() {
        isDue = true
        guard painting == nil else { return }
        painting = Task { [weak self] in
            while let self, self.isDue, !Task.isCancelled {
                self.isDue = false
                await self.paint()
                try? await Task.sleep(for: .seconds(Self.pause))
            }
            self?.painting = nil
        }
    }

    private func paint() async {
        guard let place, let source else { return }
        let zoom = place.scale * CGFloat(FloatingLayout.chatScale(forWidth: Double(CGFloat(place.width) / place.scale)))
        let size = CGSize(width: CGFloat(place.width) / zoom, height: CGFloat(place.height) / zoom)
        let messages = await source.floatingMessages(min(max(Int(size.height / 22) * 2, 8), 60)).filter { $0.moderation == .visible }
        guard place == self.place, !Task.isCancelled else { return }
        let began = CACurrentMediaTime(), look = source.floatingLook
        traits.performAsCurrent { draw(messages, look: look, place: place, zoom: zoom, size: size) }
        let spent = CACurrentMediaTime() - began
        tally.pictures += 1
        tally.seconds += spent
        tally.worst = max(tally.worst, spent)
    }

    private func draw(_ messages: [ChatMessage], look: FloatingChatLook, place: Place, zoom: CGFloat, size: CGSize) {
        let side = Self.side * place.scale / zoom, foot = Self.foot * place.scale / zoom
        let layout = MessageLayout(width: size.width - side * 2, settings: store.current, catalog: look.catalog, badges: look.badges, currentUserLogin: look.login)
        let (rows, new) = stack(messages, with: layout, height: size.height - foot)
        let grown = min(Int(new * zoom / 2) * 2, place.height), height = place.height + grown
        let bottom = (CGFloat(height) / zoom) - foot
        var sprites: [FloatingCompositor.Strip.Sprite] = []
        pictures += 1
        let picture = PlanarPicture(width: place.width, height: height, isOpaque: true) { context in
            UIGraphicsPushContext(context)
            Theme.background.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: place.width, height: height))
            context.scaleBy(x: zoom, y: zoom)
            for row in rows {
                context.saveGState()
                context.translateBy(x: side, y: bottom + row.y)
                draw(row)
                context.restoreGState()
                sprites += self.sprites(of: row, at: CGPoint(x: side, y: bottom + row.y), zoom: zoom)
            }
            UIGraphicsPopContext()
        }
        guard let picture else { return }
        newest = messages.last?.id
        dropReels()
        show(FloatingCompositor.Strip(picture: picture, sprites: sprites, grown: grown))
    }

    /// The rows that fill `height` and the new ones above it, each with how far its top is above the foot, and how much of
    /// it all is new.
    private func stack(_ messages: [ChatMessage], with layout: MessageLayout, height: CGFloat) -> (rows: [Row], new: CGFloat) {
        var rows: [Row] = [], top: CGFloat = 0, new: CGFloat = 0
        var isNew = newest.map { id in messages.contains { $0.id == id } } ?? false
        for message in messages.reversed() {
            if message.id == newest {
                isNew = false
                new = -top
            }
            guard -top < height + (isNew ? height : new) else { break }
            let laidOut = layout.layout(message)
            top -= laidOut.height
            rows.append(Row(message: message, laidOut: laidOut, y: top))
        }
        return (rows, isNew ? height : new)
    }

    private func draw(_ row: Row) {
        let laidOut = row.laidOut
        if let card = laidOut.card {
            let frame = laidOut.cardFrame(in: CGSize(width: laidOut.width, height: laidOut.height))
            let shape = UIBezierPath(roundedRect: frame, cornerRadius: card.radius)
            card.fill.setFill()
            shape.fill()
            if let bar = card.bar { draw(bar: bar, on: frame, within: shape) }
        }
        if let reply = row.message.reply, laidOut.replyHeight > 0 { ReplyPreviewView.draw(reply, in: laidOut.replyFrame(in: laidOut.width)) }
        laidOut.attributedText.drawAsLaidOut(in: laidOut.width - laidOut.textOrigin.x - ChatMetrics.edge, at: laidOut.textOrigin)
        for placement in laidOut.badgePlacements {
            guard let url = placement.badge.images.url(preferring: .x2) else { continue }
            draw(image(at: url) { [images] in await images.badgeImage(for: placement.badge, scale: .x2) }, in: placement.frame)
        }
        for placement in laidOut.emotePlacements {
            guard let image = image(of: placement.emote), !moves(image) else { continue }
            draw(image, in: placement.frame)
        }
    }

    private func draw(bar: UIColor, on frame: CGRect, within shape: UIBezierPath) {
        let context = UIGraphicsGetCurrentContext()
        context?.saveGState()
        shape.addClip()
        bar.setFill()
        UIRectFill(CGRect(x: frame.minX, y: frame.minY, width: ChatMetrics.cardBar, height: frame.height))
        context?.restoreGState()
    }

    private func draw(_ image: UIImage?, in frame: CGRect) {
        guard let image else { return }
        image.draw(in: frame.fitting(image.size))
    }

    private func moves(_ image: UIImage) -> Bool {
        guard EmoteAnimator.animationAllowed, !Motion.reduced, let image = image as? SDAnimatedImage else { return false }
        return image.animatedImageFrameCount > 1
    }

    /// The emotes of a row that move, which are laid over the picture frame by frame.
    private func sprites(of row: Row, at origin: CGPoint, zoom: CGFloat) -> [FloatingCompositor.Strip.Sprite] {
        row.laidOut.emotePlacements.compactMap { placement in
            guard let url = placement.emote.images.url(preferring: .x2), let image = Self.memo.object(forKey: url as NSURL) as? SDAnimatedImage, moves(image) else { return nil }
            let frame = placement.frame.offsetBy(dx: origin.x, dy: origin.y)
            let width = max(Self.even(frame.width * zoom), 2), height = max(Self.even(frame.height * zoom), 2)
            let key = "\(url.absoluteString) \(width)x\(height)"
            let reel = reels[key]?.reel ?? EmoteReel(image, width: width, height: height)
            reels[key] = Reel(reel: reel, usedAt: pictures)
            return FloatingCompositor.Strip.Sprite(reel: reel, x: Self.even(frame.minX * zoom), y: Self.even(frame.minY * zoom))
        }
    }

    private static func even(_ length: CGFloat) -> Int {
        Int((length / 2).rounded()) * 2
    }

    /// Lets go of emotes that are no longer on the picture, the ones gone longest first, once all of them take too much.
    private func dropReels() {
        var bytes = reels.values.reduce(0) { $0 + $1.reel.byteCount }
        guard bytes > Self.mostReelBytes else { return }
        for (key, reel) in reels.sorted(by: { $0.value.usedAt < $1.value.usedAt }) where bytes > Self.mostReelBytes && reel.usedAt < pictures {
            bytes -= reel.reel.byteCount
            reels[key] = nil
        }
    }

    private func image(of emote: Emote) -> UIImage? {
        guard let url = emote.images.url(preferring: .x2) else { return nil }
        return image(at: url) { [images] in await images.emoteImage(for: emote, scale: .x2) }
    }

    /// The picture at `url` if it is here. One that is not is loaded once, and the chat drawn again with it.
    private func image(at url: URL, load: @escaping @Sendable () async -> UIImage?) -> UIImage? {
        if let image = Self.memo.object(forKey: url as NSURL) { return image }
        guard loading.insert(url).inserted else { return nil }
        Task { [weak self] in
            guard let image = await load() else { return }
            Self.memo.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.scale * image.size.height * image.scale) * 4)
            self?.loading.remove(url)
            self?.refresh()
        }
        return nil
    }
}
