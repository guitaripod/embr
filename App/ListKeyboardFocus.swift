import UIKit

/// A hardware keyboard's place in a browsing list: the arrow keys walk the rows a finger could open, Return opens
/// the one under them, and that row wears a quiet ring and stays on screen. Touch and the pointer keep the list's
/// own selection and scrolling.
@MainActor
final class ListKeyboardFocus {
    private let collectionView: UICollectionView
    private let ring: KeyboardFocusRing
    private let feedback = UISelectionFeedbackGenerator()
    private var focused: IndexPath?
    private var observations: [NSKeyValueObservation] = []

    init(collectionView: UICollectionView, cornerRadius: CGFloat = 14) {
        self.collectionView = collectionView
        ring = KeyboardFocusRing(cornerRadius: cornerRadius)
        collectionView.addSubview(ring)
        observations = [
            collectionView.observe(\.contentOffset) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.placeRing() }
            },
            collectionView.observe(\.contentSize) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.placeRing() }
            },
            collectionView.observe(\.bounds) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.placeRing() }
            },
        ]
    }

    /// The keys the list answers. They carry no modifier and no priority over the system, so a focused control or a
    /// text field keeps the keys it owns.
    static func keyCommands(action: Selector) -> [UIKeyCommand] {
        [
            UIKeyCommand(title: String(localized: "Move Up"), action: action, input: UIKeyCommand.inputUpArrow, modifierFlags: []),
            UIKeyCommand(title: String(localized: "Move Down"), action: action, input: UIKeyCommand.inputDownArrow, modifierFlags: []),
            UIKeyCommand(title: String(localized: "Move Left"), action: action, input: UIKeyCommand.inputLeftArrow, modifierFlags: []),
            UIKeyCommand(title: String(localized: "Move Right"), action: action, input: UIKeyCommand.inputRightArrow, modifierFlags: []),
            UIKeyCommand(title: String(localized: "Open"), action: action, input: "\r", modifierFlags: []),
        ]
    }

    func handle(_ command: UIKeyCommand) {
        switch command.input {
        case UIKeyCommand.inputUpArrow: move(by: -1, vertically: true)
        case UIKeyCommand.inputDownArrow: move(by: 1, vertically: true)
        case UIKeyCommand.inputLeftArrow: move(by: -1, vertically: false)
        case UIKeyCommand.inputRightArrow: move(by: 1, vertically: false)
        case "\r": open()
        default: break
        }
    }

    /// Drops the ring for a list that has become another list: a new segment, a new search, a new sort.
    func clear() {
        focused = nil
        ring.isHidden = true
    }

    /// Puts the ring back after the list laid out again, and hides it when its row is gone.
    func refresh() {
        if let focused, !isValid(focused) { self.focused = nil }
        placeRing()
    }

    private func move(by delta: Int, vertically: Bool) {
        guard let current = focused else {
            focus(startPath(forward: delta > 0))
            return
        }
        let step = vertically ? max(rowLength(at: current), 1) : 1
        guard let target = offset(current, by: delta * step), isValid(target) else { return }
        focus(target)
    }

    private func focus(_ path: IndexPath?) {
        guard let path, isValid(path) else { return }
        focused = path
        reveal(path)
        placeRing()
        feedback.selectionChanged()
    }

    /// Opens the row under the keys the way a tap would, while that row is still the one on screen.
    private func open() {
        guard let focused, isValid(focused), let frame = frame(of: focused) else { return }
        let visible = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
        guard visible.intersects(frame) else { return }
        collectionView.delegate?.collectionView?(collectionView, didSelectItemAt: focused)
    }

    private func reveal(_ path: IndexPath) {
        guard let frame = frame(of: path) else { return }
        let visible = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
        guard !visible.contains(frame) else { return }
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: true)
    }

    private func placeRing() {
        guard let focused, let frame = frame(of: focused) else {
            ring.isHidden = true
            return
        }
        ring.applyAppearance()
        ring.frame = frame.insetBy(dx: 2, dy: 2)
        collectionView.bringSubviewToFront(ring)
        ring.isHidden = false
    }

    /// The first row on screen in the direction the keys came from, or the list's start when nothing is visible.
    private func startPath(forward: Bool) -> IndexPath? {
        let visible = collectionView.indexPathsForVisibleItems
            .filter { isValid($0) }
            .sorted { ($0.section, $0.item) < ($1.section, $1.item) }
        if forward, let first = visible.first { return first }
        if !forward, let last = visible.last { return last }
        let sections = forward ? Array(0..<collectionView.numberOfSections) : Array((0..<collectionView.numberOfSections).reversed())
        for section in sections {
            let count = collectionView.numberOfItems(inSection: section)
            if count > 0 { return IndexPath(item: forward ? 0 : count - 1, section: section) }
        }
        return nil
    }

    /// How many rows share the focused row's line: one in a list, the cover count in a grid, so Down moves a whole
    /// row rather than one card.
    private func rowLength(at path: IndexPath) -> Int {
        guard let frame = frame(of: path) else { return 1 }
        var length = 1
        var item = path.item + 1
        while item < collectionView.numberOfItems(inSection: path.section),
              let next = self.frame(of: IndexPath(item: item, section: path.section)),
              abs(next.minY - frame.minY) < 1,
              length < 12 {
            length += 1
            item += 1
        }
        return length
    }

    private func offset(_ path: IndexPath, by steps: Int) -> IndexPath? {
        var path = path
        var remaining = abs(steps)
        let forward = steps > 0
        while remaining > 0 {
            guard let next = adjacent(path, forward: forward) else { return nil }
            path = next
            remaining -= 1
        }
        return path
    }

    private func adjacent(_ path: IndexPath, forward: Bool) -> IndexPath? {
        if forward {
            if path.item + 1 < collectionView.numberOfItems(inSection: path.section) {
                return IndexPath(item: path.item + 1, section: path.section)
            }
            var section = path.section + 1
            while section < collectionView.numberOfSections {
                if collectionView.numberOfItems(inSection: section) > 0 { return IndexPath(item: 0, section: section) }
                section += 1
            }
            return nil
        }
        if path.item > 0 { return IndexPath(item: path.item - 1, section: path.section) }
        var section = path.section - 1
        while section >= 0 {
            let count = collectionView.numberOfItems(inSection: section)
            if count > 0 { return IndexPath(item: count - 1, section: section) }
            section -= 1
        }
        return nil
    }

    /// A row the keys can reach: one that exists and that the list lets a finger open.
    private func isValid(_ path: IndexPath) -> Bool {
        guard path.section < collectionView.numberOfSections, path.item < collectionView.numberOfItems(inSection: path.section) else { return false }
        return collectionView.delegate?.collectionView?(collectionView, shouldSelectItemAt: path) ?? true
    }

    private func frame(of path: IndexPath) -> CGRect? {
        guard isValid(path) else { return nil }
        return collectionView.layoutAttributesForItem(at: path)?.frame
    }
}

/// The two-point ring around the row the keyboard is on: the pointer's own highlight is the system's, and this is
/// the only mark a key press leaves.
private final class KeyboardFocusRing: UIView {
    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        isHidden = true
        layer.borderWidth = 2
        layer.cornerCurve = .continuous
        layer.cornerRadius = cornerRadius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func applyAppearance() {
        layer.borderColor = Theme.accent.resolvedColor(with: traitCollection).cgColor
    }
}
