import UIKit

/// The top of the tab. On a phone-shaped window, and beside an iPad's sidebar, the capsules stand in the bar's own row and
/// melt away before its buttons, so a chat begins right under them; where the rooms fill that row, or the reader's letters
/// are too large for it, they have a row of their own.
extension ChatsViewController {
    /// The tallest capsule the bar's row holds.
    private static let rowRoom: CGFloat = 44
    /// Between a button of the bar and the first capsule.
    private static let gap: CGFloat = 8

    private var fitsBarRow: Bool {
        guard navigationController != nil, !strip.isHidden, !VerticalBar.isPresent(in: traitCollection),
              !traitCollection.stacksRows, Self.chipHeight <= Self.rowRoom else { return false }
        return isPhoneShaped || tabBarController?.sidebar.isHidden == false
    }

    private var isPhoneShaped: Bool { !OrientationCoordinator.usesTabletLayout(for: view.bounds.size) }

    /// How far down the first line of chat begins.
    var head: CGFloat { columns.frame.minY }

    /// Puts the capsules in their place and the chats under them. On a phone the chats run to the window's sides and keep
    /// their words clear of the camera by themselves.
    func layOutRow() {
        let shares = fitsBarRow
        if shares != standsInBarRow {
            standsInBarRow = shares
            navigationItem.titleView = shares ? UIView() : nil
            updateStrip(animated: false)
        }
        showLeadingButtons()
        let safe = view.safeAreaInsets
        let runsToSides = isPhoneShaped
        var place = StripPlace.Values(
            top: safe.top, left: safe.left, right: safe.right,
            chatsLeft: runsToSides ? 0 : safe.left, chatsRight: runsToSides ? 0 : safe.right
        )
        guard shares else {
            openBarRow(nil)
            strip.fades = nil
            setStripInsets(left: 0, right: 0)
            stripPlace.apply(place)
            return
        }
        let row = barRow
        place.top = (row.middle - stripHeight.constant / 2).rounded()
        place.left = isPhoneShaped ? 0 : safe.left
        place.right = isPhoneShaped ? 0 : safe.right
        stripPlace.apply(place)
        let ends = (left: row.free.lowerBound - place.left, right: view.bounds.width - place.right - row.free.upperBound)
        setStripInsets(left: max(0, ends.left - ChatMetrics.edge), right: max(0, ends.right - ChatMetrics.edge))
        strip.fades = UIEdgeInsets(top: 0, left: ends.left, bottom: 0, right: ends.right)
        openBarRow(row.free)
    }

    /// The part of the bar's row its buttons leave free, and the line they stand on, both in this page. Before the bar has
    /// laid them out, the places they are about to take.
    private var barRow: (free: ClosedRange<CGFloat>, middle: CGFloat) {
        let safe = view.safeAreaInsets
        let leading = (navigationItem.leftBarButtonItems ?? []).last { !$0.isHidden }.flatMap { $0.frame(in: view) }.flatMap(Self.measured)
        let trailing = (navigationItem.rightBarButtonItems ?? []).last { !$0.isHidden }.flatMap { $0.frame(in: view) }.flatMap(Self.measured)
        let start = (leading?.maxX ?? safe.left) + Self.gap
        let end = (trailing?.minX ?? view.bounds.width - safe.right) - Self.gap
        let middle = (leading ?? trailing)?.midY ?? safe.top - Self.rowRoom / 2
        return (start...max(start, end), middle)
    }

    private static func measured(_ frame: CGRect) -> CGRect? {
        frame.isNull || frame.isInfinite || frame.width < 1 ? nil : frame
    }

    /// Settings and Search leave the row to the capsules where the sidebar's button beside them lists both.
    private func showLeadingButtons() {
        for item in (navigationItem.leftBarButtonItems ?? []).dropFirst() where item.isHidden != standsInBarRow {
            item.isHidden = standsInBarRow
        }
    }

    private func openBarRow(_ free: ClosedRange<CGFloat>?) {
        guard isOnScreen, let rooms = navigationController as? RoomNavigationController else { return }
        rooms.openBar(over: free.map { range in
            let bar = rooms.navigationBar
            let start = bar.convert(CGPoint(x: range.lowerBound, y: 0), from: view).x
            return start...(start + range.upperBound - range.lowerBound)
        })
    }

    /// Gives the bar back to whatever comes in front.
    func leaveBarRow() {
        (navigationController as? RoomNavigationController)?.openBar(over: nil)
    }

    /// Keeps the first capsule at rest where it rested when the room before it changes.
    private func setStripInsets(left: CGFloat, right: CGFloat) {
        guard strip.contentInset.left != left || strip.contentInset.right != right else { return }
        let rests = strip.contentOffset.x <= -strip.contentInset.left + 1
        strip.contentInset = UIEdgeInsets(top: 0, left: left, bottom: 0, right: right)
        if rests { strip.contentOffset.x = -left }
    }

    /// Brings a chat's capsule into the middle of the row.
    func reveal(_ id: String) {
        guard let index = stripSource.indexPath(for: .chat(id)) else { return }
        strip.scrollToItem(at: index, at: .centeredHorizontally, animated: !Motion.reduced)
    }
}

/// Where the capsules and the chats under them stand on the page.
@MainActor
final class StripPlace {
    struct Values: Equatable {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var right: CGFloat = 0
        var chatsLeft: CGFloat = 0
        var chatsRight: CGFloat = 0
    }

    private var values = Values()
    private let top: NSLayoutConstraint
    private let sides: [NSLayoutConstraint]

    init(strip: UIView, columns: UIView, in page: UIView) {
        top = strip.topAnchor.constraint(equalTo: page.topAnchor)
        sides = [
            strip.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: strip.trailingAnchor),
            columns.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: columns.trailingAnchor),
        ]
        NSLayoutConstraint.activate([top] + sides)
    }

    func apply(_ next: Values) {
        guard next != values else { return }
        values = next
        top.constant = next.top
        for (constraint, constant) in zip(sides, [next.left, next.right, next.chatsLeft, next.chatsRight]) { constraint.constant = constant }
    }
}

/// The strip itself, which says whenever it has laid its capsules out: it measures them as they come on screen, later than
/// the page around it.
final class ChatStripView: UICollectionView {
    var onLayout: (() -> Void)?
    /// How far in from its ends the capsules melt away, where buttons stand.
    var fades: UIEdgeInsets? {
        didSet {
            guard fades != oldValue else { return }
            layer.mask = fades == nil ? nil : fade
            placeFade()
        }
    }

    private static let fadeLength: CGFloat = 22
    /// The room between a capsule at rest and the button before it, which its glow may take.
    private static let margin: CGFloat = 8
    /// How far a capsule's effect reaches over and under it.
    private static let reach: CGFloat = 40

    private let fade: CAGradientLayer = {
        let fade = CAGradientLayer()
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [UIColor.clear, .black, .black, .clear].map(\.cgColor)
        return fade
    }()

    /// Under a bar iOS 26 thins a list's rows out, which here are the capsules standing in the bar's own row.
    func staysClearUnderBar() {
        guard #available(iOS 26.0, *) else { return }
        for effect in [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect] { effect.isHidden = true }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeFade()
        onLayout?()
    }

    /// The row is whole at an end it cannot be pulled past, and melts away where more of it lies.
    private func placeFade() {
        guard let fades, bounds.width > 0 else { return }
        let shown = bounds.inset(by: fades).insetBy(dx: -Self.margin, dy: -Self.reach)
        guard shown.width > Self.fadeLength * 3 else { return }
        let before = contentOffset.x + contentInset.left
        let after = contentSize.width + contentInset.right - bounds.maxX
        let lengths = [before, after].map { min(Self.fadeLength, max(0, $0)) / shown.width }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = shown
        fade.locations = [0, NSNumber(value: lengths[0]), NSNumber(value: 1 - lengths[1]), 1]
        CATransaction.commit()
    }
}
