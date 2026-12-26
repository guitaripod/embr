import UIKit

/// A small device drawn from a few numbers: Embr with a stream's page over a room, the floating player on the room's tab
/// bar, or the Home Screen with a picture in picture window. Every part is placed by frame from the scene, so a change of
/// scene can be animated as a whole, and the same drawing serves the moving picture and the still ones on the choices.
@MainActor
final class FloatingStageView: UIView {
    struct Scene: Equatable {
        enum Player: Equatable { case none, small, open }

        /// Whether the Home Screen is in front instead of Embr.
        var isHome = false
        /// How far the stream's page has gone, from filling the screen, 0, into the room's first picture, 1.
        var left: CGFloat = 1
        var player = Player.open
        var lines = 3
        /// How many more messages have come, which moves every chat up by as many lines.
        var arrived = 0
        var chat = FloatingChatChoice.below
        var isWindowSmall = false
        /// How far the stream has shrunk into its window over the Home Screen.
        var floats: CGFloat = 1
    }

    var scene = Scene() {
        didSet { if scene != oldValue { place() } }
    }

    /// The device this one is drawn after.
    let isPad: Bool
    static let mostLines = Settings.floatingChatLinesRange.upperBound
    private static let feedLines = 28

    var aspect: CGFloat { isPad ? 1.36 : 0.64 }
    /// A drawn point, so every part keeps its share of the device at any size.
    private var unit: CGFloat { bounds.width / (isPad ? 380 : 190) }

    private let room = UIView()
    private let roomTitle = UIView()
    private var rows: [DrawnRow] = []
    private let player = UIView()
    private let playerPicture = DrawnPicture()
    private let playerName = UIView()
    private let playerTitle = UIView()
    private let playerButtons = [UIView(), UIView()]
    private let playerChat = DrawnChat(count: FloatingStageView.feedLines, words: Theme.secondaryText)
    private let tabBar = UIView()
    private var tabs: [UIView] = []
    private let page = UIView()
    private let pagePicture = DrawnPicture()
    private let pageChat = DrawnChat(count: FloatingStageView.feedLines, words: Theme.secondaryText)
    private let home = DrawnWallpaper()
    private var icons: [UIView] = []
    private let pip = UIView()
    private let windowPicture = DrawnPicture()
    private let windowChat = DrawnChat(count: FloatingStageView.feedLines, words: .white)

    init(isPad: Bool = UIDevice.current.userInterfaceIdiom == .pad) {
        self.isPad = isPad
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = Theme.background
        layer.cornerCurve = .continuous
        buildRoom()
        buildPlayer()
        buildHome()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in view.drawEdges() }
        drawEdges()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildRoom() {
        room.backgroundColor = Theme.background
        addSubview(room)
        roomTitle.backgroundColor = Theme.primaryText.withAlphaComponent(0.85)
        room.addSubview(roomTitle)
        rows = (0..<(isPad ? 9 : 6)).map { DrawnRow(tint: DrawnPicture.Tint.allCases[$0 % DrawnPicture.Tint.allCases.count]) }
        rows.forEach(room.addSubview)
        addSubview(player)
        tabBar.backgroundColor = Theme.surfaceElevated
        addSubview(tabBar)
        tabs = (0..<5).map { index in
            let tab = UIView()
            tab.backgroundColor = index == 1 ? Theme.accent : Theme.secondaryText.withAlphaComponent(0.6)
            tabBar.addSubview(tab)
            return tab
        }
        page.backgroundColor = Theme.background
        page.clipsToBounds = true
        page.addSubview(pageChat)
        page.addSubview(pagePicture)
        addSubview(page)
    }

    private func buildPlayer() {
        player.backgroundColor = Theme.surfaceElevated
        player.clipsToBounds = true
        player.layer.cornerCurve = .continuous
        playerName.backgroundColor = Theme.primaryText.withAlphaComponent(0.85)
        playerTitle.backgroundColor = Theme.secondaryText.withAlphaComponent(0.5)
        playerButtons.forEach { $0.backgroundColor = Theme.secondaryText.withAlphaComponent(0.35) }
        ([playerChat, playerPicture, playerName, playerTitle] + playerButtons).forEach(player.addSubview)
    }

    private func buildHome() {
        addSubview(home)
        let colors: [UIColor] = [.systemGreen, .systemBlue, .systemOrange, .systemYellow, .systemTeal, .systemPink, .systemIndigo, .white]
        icons = (0..<(isPad ? 24 : 20)).map { index in
            let icon = UIView()
            icon.backgroundColor = colors[(index * 3 + index / 4) % colors.count].withAlphaComponent(0.85)
            icon.layer.cornerCurve = .continuous
            home.addSubview(icon)
            return icon
        }
        pip.backgroundColor = UIColor(white: 0.07, alpha: 1)
        pip.clipsToBounds = true
        pip.layer.cornerCurve = .continuous
        pip.addSubview(windowChat)
        pip.addSubview(windowPicture)
        home.addSubview(pip)
        bringSubviewToFront(page)
    }

    private func drawEdges() {
        let edge = Theme.secondaryText.withAlphaComponent(0.35).resolvedColor(with: traitCollection).cgColor
        layer.borderColor = edge
        player.layer.borderColor = edge
        tabBar.layer.borderColor = edge
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        place()
    }

    /// Puts every part where the scene has it.
    private func place() {
        guard bounds.width > 0 else { return }
        layer.cornerRadius = (isPad ? 14 : 22) * unit
        layer.borderWidth = max(1, 1.5 * unit)
        placeRoom()
        placePlayer()
        placePage()
        placeHome()
    }

    private func placeRoom() {
        room.frame = bounds
        let side = 12 * unit, top = (isPad ? 34 : 30) * unit
        roomTitle.frame = CGRect(x: side, y: 14 * unit, width: 46 * unit, height: 8 * unit)
        roomTitle.layer.cornerRadius = 4 * unit
        let columns: CGFloat = isPad ? 3 : 1
        let gap = 10 * unit, width = (bounds.width - side * 2 - gap * (columns - 1)) / columns
        let height = isPad ? width * 9 / 16 + 16 * unit : 38 * unit
        for (index, row) in rows.enumerated() {
            let column = CGFloat(index % Int(columns)), line = CGFloat(index / Int(columns))
            row.frame = CGRect(x: side + column * (width + gap), y: top + line * (height + 8 * unit), width: width, height: height)
            row.place(unit: unit, isStacked: isPad)
        }
        let bar = barFrame
        tabBar.frame = bar
        tabBar.layer.cornerRadius = bar.height / 2
        tabBar.layer.borderWidth = max(0.5, 0.75 * unit)
        let dot = (isPad ? 6 : 9) * unit
        for (index, tab) in tabs.enumerated() {
            tab.bounds.size = CGSize(width: dot, height: dot)
            tab.center = CGPoint(x: bar.width * (CGFloat(index) + 0.5) / CGFloat(tabs.count), y: bar.height / 2)
            tab.layer.cornerRadius = dot * 0.32
        }
    }

    private var barFrame: CGRect {
        isPad
            ? CGRect(x: bounds.midX - 55 * unit, y: 9 * unit, width: 110 * unit, height: 17 * unit)
            : CGRect(x: 12 * unit, y: bounds.height - 40 * unit, width: bounds.width - 24 * unit, height: 29 * unit)
    }

    private static let playerSide: CGFloat = 6
    private static let line: CGFloat = 9

    private func placePlayer() {
        let bar = barFrame, side = Self.playerSide * unit
        let width = isPad ? 132 * unit : bar.width
        let isOpen = scene.player == .open
        let picture = CGSize(width: (isOpen ? 84 : 40) * unit, height: (isOpen ? 47 : 22.5) * unit)
        let chat = isOpen ? CGFloat(scene.lines) * Self.line * unit + 3 * unit : 0
        let own = scene.player == .none ? 0 : side + picture.height + chat + side
        let base = isPad ? 0 : bar.height
        let foot = isPad ? bounds.height - 10 * unit : bar.maxY
        player.frame = CGRect(x: isPad ? bounds.width - width - 10 * unit : bar.minX, y: foot - base - own, width: width, height: base + own)
        player.layer.cornerRadius = 14 * unit
        player.layer.borderWidth = max(0.5, 0.75 * unit)
        player.alpha = scene.player == .none ? 0 : 1
        playerPicture.frame = CGRect(origin: CGPoint(x: side, y: side), size: picture)
        playerPicture.place(radius: 5 * unit)
        let wordsX = side + picture.width + 6 * unit, wordsY = side + (isOpen ? 3 : 5) * unit
        let room = isOpen ? width - wordsX - side : width - wordsX - 36 * unit
        playerName.frame = CGRect(x: wordsX, y: wordsY, width: room * 0.8, height: 5 * unit)
        playerTitle.frame = CGRect(x: wordsX, y: wordsY + 8 * unit, width: room, height: 4 * unit)
        playerName.layer.cornerRadius = 2.5 * unit
        playerTitle.layer.cornerRadius = 2 * unit
        let button = 13 * unit
        for (index, view) in playerButtons.enumerated() {
            view.frame = CGRect(
                x: width - side - button * CGFloat(2 - index) - 3 * unit * CGFloat(1 - index),
                y: side + (isOpen ? picture.height - button : (picture.height - button) / 2),
                width: button, height: button
            )
            view.layer.cornerRadius = button / 2
        }
        playerChat.frame = CGRect(x: side, y: side + picture.height + 3 * unit, width: width - side * 2, height: max(0, chat - 3 * unit))
        playerChat.alpha = isOpen ? 1 : 0
        playerChat.place(line: Self.line * unit, arrived: scene.arrived)
    }

    /// The stream's page shrinks into the room's first picture, or over the Home Screen into the window that takes over.
    private func placePage() {
        let gone = scene.isHome ? scene.floats : scene.left
        let target = scene.isHome ? windowFrame : rows[0].convert(rows[0].picture.frame, to: self)
        let frame = Self.between(bounds, target, gone)
        page.frame = frame
        page.layer.cornerRadius = (isPad ? 14 : 22) * unit * (1 - gone) + 4 * unit * gone
        page.alpha = gone >= 1 ? 0 : 1
        let full = isPad ? CGSize(width: frame.width * 0.7, height: frame.height) : CGSize(width: frame.width, height: frame.width * 9 / 16)
        let shown = CGSize(width: full.width + (frame.width - full.width) * gone, height: isPad ? full.width * 9 / 16 : full.height)
        let top = (isPad ? (frame.height - shown.height) / 2 : 18 * unit) * (1 - gone)
        pagePicture.frame = CGRect(x: 0, y: top, width: shown.width, height: shown.height)
        pagePicture.place(radius: 0)
        pageChat.frame = isPad
            ? CGRect(x: shown.width + 8 * unit, y: 0, width: max(0, frame.width - shown.width - 16 * unit), height: max(0, frame.height - 12 * unit))
            : CGRect(x: 10 * unit, y: top + shown.height + 6 * unit, width: frame.width - 20 * unit, height: max(0, frame.height - top - shown.height - 20 * unit))
        pageChat.alpha = 1 - gone
        pageChat.place(line: 12 * unit, arrived: scene.arrived)
    }

    private func placeHome() {
        home.frame = bounds
        home.alpha = scene.isHome ? 1 : 0
        let columns = isPad ? 6 : 4, side = (isPad ? 34 : 16) * unit, icon = (isPad ? 30 : 27) * unit
        let gap = (bounds.width - side * 2 - icon * CGFloat(columns)) / CGFloat(columns - 1)
        let dockRow = icons.count / columns - 1
        for (index, view) in icons.enumerated() {
            let row = index / columns
            let y = row == dockRow ? bounds.height - icon - 14 * unit : 26 * unit + CGFloat(row) * (icon + (isPad ? 22 : 15) * unit)
            view.frame = CGRect(x: side + CGFloat(index % columns) * (icon + gap), y: y, width: icon, height: icon)
            view.layer.cornerRadius = icon * 0.26
        }
        let rest = windowFrame
        pip.frame = Self.between(bounds, rest, scene.floats)
        pip.layer.cornerRadius = 22 * unit + (9 - 22) * unit * scene.floats
        placeWindow(in: pip.bounds.size)
    }

    /// The window at rest over the lower part of the screen, as wide as the device lets it be or as small as iOS opens it.
    private var windowFrame: CGRect {
        let widest = isPad ? 150 * unit : bounds.width - 16 * unit
        let width = widest * (scene.isWindowSmall ? 0.62 : 1)
        let height: CGFloat = switch scene.chat {
        case .below: width * 9 / 16 + width * 0.4
        case .beside: width * 0.65 * 9 / 16
        case .off: width * 9 / 16
        }
        let foot = bounds.height - (isPad ? 12 : 50) * unit
        return CGRect(x: bounds.width - 8 * unit - width, y: foot - height, width: width, height: height)
    }

    private func placeWindow(in size: CGSize) {
        let beside = scene.chat == .beside
        let picture = beside ? CGSize(width: size.width * 0.65, height: size.width * 0.65 * 9 / 16) : CGSize(width: size.width, height: size.width * 9 / 16)
        windowPicture.frame = CGRect(origin: .zero, size: picture)
        windowPicture.place(radius: 0)
        let inset = 6 * unit
        windowChat.frame = beside
            ? CGRect(x: picture.width + inset, y: inset / 2, width: max(0, size.width - picture.width - inset * 2), height: max(0, size.height - inset))
            : CGRect(x: inset, y: picture.height + inset / 2, width: size.width - inset * 2, height: max(0, size.height - picture.height - inset))
        windowChat.alpha = scene.chat == .off ? 0 : 1
        windowChat.place(line: (scene.isWindowSmall ? 7 : 9.5) * unit, arrived: scene.arrived)
    }

    private static func between(_ from: CGRect, _ to: CGRect, _ share: CGFloat) -> CGRect {
        CGRect(
            x: from.minX + (to.minX - from.minX) * share, y: from.minY + (to.minY - from.minY) * share,
            width: from.width + (to.width - from.width) * share, height: from.height + (to.height - from.height) * share
        )
    }
}

/// A stream as a few shapes: a sky of two colors and somebody in front of it.
@MainActor
private final class DrawnPicture: UIView {
    enum Tint: CaseIterable {
        case dusk, sea, forest, sand

        var colors: [UIColor] {
            switch self {
            case .dusk: [UIColor(red: 0.36, green: 0.16, blue: 0.62, alpha: 1), UIColor(red: 0.96, green: 0.45, blue: 0.3, alpha: 1)]
            case .sea: [UIColor(red: 0.06, green: 0.3, blue: 0.55, alpha: 1), UIColor(red: 0.2, green: 0.72, blue: 0.78, alpha: 1)]
            case .forest: [UIColor(red: 0.05, green: 0.32, blue: 0.27, alpha: 1), UIColor(red: 0.56, green: 0.78, blue: 0.36, alpha: 1)]
            case .sand: [UIColor(red: 0.5, green: 0.2, blue: 0.24, alpha: 1), UIColor(red: 0.95, green: 0.72, blue: 0.36, alpha: 1)]
            }
        }
    }

    override static var layerClass: AnyClass { CAGradientLayer.self }
    private let head = UIView()
    private let shoulders = UIView()

    init(tint: Tint = .dusk) {
        super.init(frame: .zero)
        clipsToBounds = true
        if let gradient = layer as? CAGradientLayer {
            gradient.colors = tint.colors.map(\.cgColor)
            gradient.startPoint = .zero
            gradient.endPoint = CGPoint(x: 1, y: 1)
        }
        for part in [shoulders, head] {
            part.backgroundColor = UIColor(white: 0.05, alpha: 0.55)
            addSubview(part)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func place(radius: CGFloat) {
        layer.cornerRadius = radius
        let size = bounds.size, face = size.height * 0.3
        head.frame = CGRect(x: size.width / 2 - face / 2, y: size.height * 0.28, width: face, height: face)
        head.layer.cornerRadius = face / 2
        let body = size.height * 0.66
        shoulders.frame = CGRect(x: size.width / 2 - body / 2, y: size.height * 0.64, width: body, height: size.height * 0.6)
        shoulders.layer.cornerRadius = size.height * 0.2
    }
}

/// A channel in a room's list: its picture and two lines of words, beside it or under it.
@MainActor
private final class DrawnRow: UIView {
    let picture: DrawnPicture
    private let bars = [UIView(), UIView()]

    init(tint: DrawnPicture.Tint) {
        picture = DrawnPicture(tint: tint)
        super.init(frame: .zero)
        addSubview(picture)
        bars[0].backgroundColor = Theme.primaryText.withAlphaComponent(0.6)
        bars[1].backgroundColor = Theme.secondaryText.withAlphaComponent(0.4)
        bars.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func place(unit: CGFloat, isStacked: Bool) {
        let size = bounds.size
        picture.frame = isStacked ? CGRect(x: 0, y: 0, width: size.width, height: size.width * 9 / 16) : CGRect(x: 0, y: 0, width: size.height * 16 / 9, height: size.height)
        picture.place(radius: 5 * unit)
        let x = isStacked ? 0 : picture.frame.width + 8 * unit, y = isStacked ? picture.frame.height + 4 * unit : size.height * 0.24
        for (index, bar) in bars.enumerated() {
            let height = (isStacked ? 3.5 : 5) * unit
            bar.frame = CGRect(x: x, y: y + CGFloat(index) * (height + (isStacked ? 2.5 : 6) * unit), width: (size.width - x) * [0.6, 0.85][index], height: height)
            bar.layer.cornerRadius = height / 2
        }
    }
}

/// Lines of chat that end at the foot of their room. The names' colors go with a message as it moves up.
@MainActor
private final class DrawnChat: UIView {
    private static let names: [UIColor] = [.systemPink, .systemTeal, .systemYellow, .systemGreen, .systemPurple, .systemOrange, .systemBlue]
    private static let lengths: [CGFloat] = [0.62, 0.4, 0.68, 0.3, 0.55, 0.46, 0.6]
    private let lines: [(name: UIView, words: UIView)]

    init(count: Int, words: UIColor) {
        lines = (0..<count).map { index in
            let name = UIView(), text = UIView()
            name.backgroundColor = Self.names[index % Self.names.count]
            text.backgroundColor = words.withAlphaComponent(0.5)
            return (name, text)
        }
        super.init(frame: .zero)
        clipsToBounds = true
        lines.forEach { addSubview($0.name); addSubview($0.words) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The first `arrived` of the last lines wait under the foot until they have come.
    func place(line: CGFloat, arrived: Int) {
        let waiting = FloatingDemoView.arrivals - arrived, height = line * 0.46
        for (index, parts) in lines.enumerated() {
            let y = bounds.height - CGFloat(lines.count - index - waiting) * line + (line - height) / 2
            parts.name.frame = CGRect(x: 0, y: y, width: bounds.width * 0.22, height: height)
            parts.words.frame = CGRect(x: bounds.width * 0.22 + height, y: y, width: bounds.width * Self.lengths[index % Self.lengths.count], height: height)
            parts.name.layer.cornerRadius = height / 2
            parts.words.layer.cornerRadius = height / 2
        }
    }
}

/// The Home Screen's own backdrop.
@MainActor
private final class DrawnWallpaper: UIView {
    override static var layerClass: AnyClass { CAGradientLayer.self }

    init() {
        super.init(frame: .zero)
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.colors = [UIColor(red: 0.1, green: 0.17, blue: 0.4, alpha: 1), UIColor(red: 0.28, green: 0.47, blue: 0.68, alpha: 1), UIColor(red: 0.85, green: 0.6, blue: 0.6, alpha: 1)].map(\.cgColor)
        gradient.startPoint = CGPoint(x: 0.3, y: 0)
        gradient.endPoint = CGPoint(x: 0.7, y: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
