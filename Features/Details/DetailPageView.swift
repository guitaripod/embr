import UIKit
import MidgarCore

/// A scrolling page of sections, at most ``DetailStyle/maxContentWidth`` wide and centred, under a hero that may run
/// under the navigation bar to the top edge.
///
/// The page is a table with one row a section, so only the sections on screen are ever laid out: as one stack, every
/// section another source added laid the whole page out again, 20 to 30 ms on an iPhone XS each time.
@MainActor
final class DetailPageView: UIView, UITableViewDataSource, UITableViewDelegate {
    let scrollView = UITableView(frame: .zero, style: .plain)
    var onScroll: ((UIScrollView) -> Void)?
    var logName = "detail page"

    private let heroCell = DetailHeroCell()
    private let heroSlot = UIStackView()
    private var hero: DetailHeroView?
    private static let heroSpacing: CGFloat = 20
    private var built: [String: (signature: String, cell: DetailBlockCell?)] = [:]
    private var wanted: [DetailBlock] = []
    private var shown: [String] = []
    private var heights: [String: CGFloat] = [:]
    private var buildSteps: CADisplayLink?
    private var stepTally = (sections: 0, frames: 0, longest: 0.0)
    private var slowest = (key: "", time: 0.0)
    private static let frameBudget: CFTimeInterval = 0.006

    init() {
        super.init(frame: .zero)
        backgroundColor = Theme.background
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.backgroundColor = .clear
        scrollView.separatorStyle = .none
        scrollView.allowsSelection = false
        scrollView.cellLayoutMarginsFollowReadableWidth = false
        scrollView.sectionHeaderTopPadding = 0
        scrollView.rowHeight = UITableView.automaticDimension
        scrollView.estimatedRowHeight = 320
        scrollView.selfSizingInvalidation = .enabledIncludingConstraints
        scrollView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 12))
        scrollView.dataSource = self
        scrollView.delegate = self
        addSubview(scrollView)

        heroSlot.axis = .vertical
        heroSlot.translatesAutoresizingMaskIntoConstraints = false
        heroCell.backgroundColor = .clear
        heroCell.selectionStyle = .none
        heroCell.contentView.addSubview(heroSlot)
        heroCell.height = { [heroSlot] width in
            let room = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
            return heroSlot.systemLayoutSizeFitting(room, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height + Self.heroSpacing
        }

        let foot = heroSlot.bottomAnchor.constraint(equalTo: heroCell.contentView.bottomAnchor, constant: -Self.heroSpacing)
        foot.priority = .required - 1
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            heroSlot.topAnchor.constraint(equalTo: heroCell.contentView.topAnchor),
            heroSlot.leadingAnchor.constraint(equalTo: heroCell.leadingAnchor),
            heroSlot.trailingAnchor.constraint(equalTo: heroCell.trailingAnchor),
            foot,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setHero(_ hero: DetailHeroView) {
        self.hero = hero
        heroSlot.addArrangedSubview(hero)
        fitHero()
    }

    /// The page fits its header before the table under it measures the rows, and goes by its own size: a page that was turned
    /// hears of its new size class only after that, and the table does not measure the row again then, so the header's row
    /// kept the height of the other side, with nothing under the name but an empty screen. A row does not know either what
    /// covers the page's sides, since the table keeps its content clear of that.
    private func fitHero() {
        guard let hero, hero.fit(under: safeAreaInsets, isShort: OrientationCoordinator.isSideways(bounds.size)) else { return }
        heroCell.invalidateIntrinsicContentSize()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitHero()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        fitHero()
        scrollView.contentInset.bottom = safeAreaInsets.bottom
        scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: safeAreaInsets.top, left: 0, bottom: safeAreaInsets.bottom, right: 0)
    }

    /// The width a section gets in the page as it is now.
    var contentWidth: CGFloat {
        let room = bounds.width - safeAreaInsets.left - safeAreaInsets.right - 2 * DetailStyle.gutter
        return max(min(room, DetailStyle.maxContentWidth), 0)
    }

    func scrollToTop() {
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: true)
    }

    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : shown.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard indexPath.section == 1, let cell = built[shown[indexPath.row]]?.cell else { return heroCell }
        return cell
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        onScroll?(scrollView)
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        heights[key(at: indexPath)] = cell.bounds.height
    }

    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard indexPath.section == 0 || indexPath.row < shown.count else { return }
        heights[key(at: indexPath)] = cell.bounds.height
    }

    /// The height a row last had on screen, so scrolling back up over rows measured before does not jump.
    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        heights[key(at: indexPath)] ?? (indexPath.section == 0 ? 520 : 320)
    }

    private func key(at indexPath: IndexPath) -> String {
        indexPath.section == 0 ? "hero" : shown[indexPath.row]
    }

    /// Lays the page out from its blocks. Only a block whose signature changed is built again, and the builds are
    /// spread over frames, as many as fit in a few milliseconds each, top first: a page whose sources answer together
    /// held an iPhone XS for 130 ms when every section was built in one go. A block waiting its turn keeps showing what
    /// it showed before.
    func setBlocks(_ blocks: [DetailBlock]) {
        wanted = blocks
        buildWithinBudget()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopSteps()
        } else if hasUnbuilt {
            startSteps()
        }
    }

    private var hasUnbuilt: Bool {
        wanted.contains { built[$0.key]?.signature != $0.signature }
    }

    @objc private func buildOnFrame() {
        buildWithinBudget()
    }

    private func buildWithinBudget() {
        let started = CACurrentMediaTime()
        var builtAny = false
        var left = false
        for block in wanted where built[block.key]?.signature != block.signature {
            if builtAny, CACurrentMediaTime() - started > Self.frameBudget {
                left = true
                break
            }
            let began = CACurrentMediaTime()
            built[block.key] = (block.signature, cell(holding: block.make(), of: block))
            let time = CACurrentMediaTime() - began
            if time > slowest.time { slowest = (block.key, time) }
            builtAny = true
            stepTally.sections += 1
        }
        arrange()
        guard builtAny else { return }
        stepTally.frames += 1
        stepTally.longest = max(stepTally.longest, CACurrentMediaTime() - started)
        if left {
            startSteps()
        } else {
            stopSteps()
            MidgarLog.info("\(logName) built \(stepTally.sections) sections over \(stepTally.frames) frames, longest \(Int(stepTally.longest * 1000)) ms, slowest section \(slowest.key) \(Int(slowest.time * 1000)) ms", category: .ui)
            stepTally = (0, 0, 0)
            slowest = ("", 0)
        }
    }

    /// The row for a block's view: the block's own row again when it has one, so a section built anew replaces its
    /// content in place.
    private func cell(holding view: UIView?, of block: DetailBlock) -> DetailBlockCell? {
        guard let view else { return nil }
        let cell = built[block.key]?.cell ?? DetailBlockCell()
        cell.hold(view, gap: block.gap)
        return cell
    }

    /// Shows the built sections in the blocks' order, inserting and removing rows for the ones that came or went. The
    /// rows change inside the update, since a table that has not loaded yet counts its old rows as the update begins.
    private func arrange() {
        let keys = Set(wanted.map(\.key))
        built = built.filter { keys.contains($0.key) }
        let next = wanted.map(\.key).filter { built[$0]?.cell != nil }
        guard next != shown else { return }
        let difference = next.difference(from: shown)
        guard window != nil else {
            shown = next
            scrollView.reloadData()
            return
        }
        UIView.performWithoutAnimation {
            scrollView.performBatchUpdates {
                shown = next
                let removed = difference.removals.map { Self.row(of: $0) }
                let inserted = difference.insertions.map { Self.row(of: $0) }
                if !removed.isEmpty { scrollView.deleteRows(at: removed, with: .none) }
                if !inserted.isEmpty { scrollView.insertRows(at: inserted, with: .none) }
            }
        }
    }

    private static func row(of change: CollectionDifference<String>.Change) -> IndexPath {
        switch change {
        case let .insert(offset, _, _), let .remove(offset, _, _): IndexPath(row: offset, section: 1)
        }
    }

    private func startSteps() {
        guard buildSteps == nil, window != nil else { return }
        let steps = CADisplayLink(target: self, selector: #selector(buildOnFrame))
        steps.preferredFrameRateRange = MidgarFrameRate.follow.range()
        steps.add(to: .main, forMode: .common)
        buildSteps = steps
    }

    private func stopSteps() {
        buildSteps?.invalidate()
        buildSteps = nil
    }
}

/// The header's row. The header runs to the row's edges, past the safe area the table keeps its content in and measures, so
/// the header is asked itself for its height at the width the row is about to have: a page that grew as an iPad was turned
/// kept the height of the narrower one, and the name was cut.
@MainActor
private final class DetailHeroCell: UITableViewCell {
    var height: ((_ width: CGFloat) -> CGFloat)?

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority, verticalFittingPriority vertical: UILayoutPriority
    ) -> CGSize {
        guard let height else {
            return super.systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: horizontal, verticalFittingPriority: vertical)
        }
        return CGSize(width: targetSize.width, height: height(targetSize.width))
    }
}

/// One section's row: the section centred, at most ``DetailStyle/maxContentWidth`` wide, inside the gutters (the table
/// keeps rows inside the safe area), with the space to the next section under it.
///
/// The section's width outranks its hold on the row's foot. The table gives a row its old height until it has measured
/// the new one, and a section of pictures at fixed shapes met a height too low for it by growing narrow instead, which
/// the table then measured and kept: a profile's panels stood 28 points wide.
@MainActor
private final class DetailBlockCell: UITableViewCell {
    private var content: UIView?

    init() {
        super.init(style: .default, reuseIdentifier: nil)
        backgroundColor = .clear
        selectionStyle = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func hold(_ view: UIView, gap: CGFloat) {
        content?.removeFromSuperview()
        content = view
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        let width = view.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -2 * DetailStyle.gutter)
        width.priority = .required - 1
        let foot = view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -gap)
        foot.priority = .required - 2
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: contentView.topAnchor),
            foot,
            view.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            view.widthAnchor.constraint(lessThanOrEqualToConstant: DetailStyle.maxContentWidth),
            view.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: DetailStyle.gutter),
            width,
        ])
    }
}

/// One section of a detail page: a key that names it, a signature of what it shows, the space under it and how to
/// build it.
struct DetailBlock {
    let key: String
    let signature: String
    let gap: CGFloat
    let make: @MainActor () -> UIView?

    init(_ key: String, _ signature: String, gap: CGFloat = 28, make: @escaping @MainActor () -> UIView?) {
        self.key = key
        self.signature = signature
        self.gap = gap
        self.make = make
    }
}
