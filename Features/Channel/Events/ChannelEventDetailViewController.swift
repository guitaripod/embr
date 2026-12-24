import UIKit
import Combine
import EmbrCore

/// Everything about the channel's poll or prediction, live: the standing and the clock, how the shares moved while the
/// page watched, every choice with its votes or points (a prediction's outcomes with their biggest predictors), and
/// the facts: totals, how voting works, when it started and how long it runs. Voting itself happens on Twitch, which
/// offers no way for another app to vote, so the page ends with a way there.
@MainActor
final class ChannelEventDetailViewController: UIViewController {
    private let controller: ChannelEventController
    private let channelLogin: String
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let kindLabel = PaddedLabel()
    private let clock = EventClockView()
    private let titleLabel = UILabel()
    private let standingLabel = UILabel()
    private let chartCard = UIView()
    private let chart = EventRaceChartView()
    private let chartCaption = UILabel()
    private let rowsHeader = UILabel()
    private let rowsStack = UIStackView()
    private var rowViews: [EventRowView] = []
    private var predictorLists: [UILabel] = []
    private let factsStack = UIStackView()
    private let twitchButton = UIButton(type: .system)
    private var previous: EventTally?
    private var ticker: Timer?
    private var cancellables = Set<AnyCancellable>()

    init(controller: ChannelEventController, channelLogin: String) {
        self.controller = controller
        self.channelLogin = channelLogin
        super.init(nibName: nil, bundle: nil)
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        build()
        controller.tallies
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tally in
                MainActor.assumeIsolated { self?.show(tally) }
            }
            .store(in: &cancellables)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        guard let tally = previous else { return }
        clock.show(tally, now: Date().timeIntervalSince1970)
    }

    private func show(_ tally: EventTally?) {
        guard let tally else {
            standingLabel.text = String(localized: "This poll or prediction has ended.")
            return
        }
        let now = Date().timeIntervalSince1970
        let gains = tally.changes(since: previous).gains
        previous = tally
        kindLabel.text = EventStyle.kindName(tally).uppercased()
        kindLabel.backgroundColor = (tally.kind == .prediction && tally.rows.count == 2 ? EventStyle.predictionBlue : Theme.accent).withAlphaComponent(0.2)
        titleLabel.text = tally.title
        standingLabel.text = EventStyle.standing(tally)
        clock.show(tally, now: now)
        chart.show(controller.history, tally: tally)
        chartCaption.text = chart.hasLine
            ? String(localized: "Shares since you opened the channel, live.")
            : String(localized: "The race draws itself here as votes come in.")
        rowsHeader.text = tally.kind == .poll ? String(localized: "Choices") : String(localized: "Outcomes")
        setRowCount(tally.rows.count)
        for (index, row) in tally.rows.enumerated() {
            rowViews[index].show(row, kind: tally.kind, phase: tally.phase, color: EventStyle.color(for: tally, row: index), size: .large, gain: index < gains.count ? gains[index] : 0)
            let predictors = row.topContributors.filter { $0.amount > 0 }
            predictorLists[index].isHidden = predictors.isEmpty
            predictorLists[index].text = predictors.isEmpty ? nil : String(localized: "Biggest: ") + predictors.map { "\($0.name) \(ShortNumber.text($0.amount))" }.dotted
        }
        showFacts(tally)
        twitchButton.configuration?.title = tally.phase == .open
            ? (tally.kind == .poll ? String(localized: "Vote on Twitch") : String(localized: "Predict on Twitch"))
            : String(localized: "Open on Twitch")
    }

    private func setRowCount(_ count: Int) {
        while rowViews.count < count {
            let row = EventRowView()
            let predictors = UILabel()
            predictors.font = .systemFont(ofSize: 12, weight: .medium)
            predictors.textColor = Theme.secondaryText
            predictors.numberOfLines = 2
            let group = UIStackView(arrangedSubviews: [row, predictors])
            group.axis = .vertical
            group.spacing = 4
            group.isLayoutMarginsRelativeArrangement = false
            rowsStack.addArrangedSubview(group)
            rowViews.append(row)
            predictorLists.append(predictors)
        }
        for (index, row) in rowViews.enumerated() {
            row.superview?.isHidden = index >= count
        }
    }

    private func showFacts(_ tally: EventTally) {
        factsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (name, value) in facts(tally) {
            factsStack.addArrangedSubview(EventFactRow(name, value))
        }
    }

    private func facts(_ tally: EventTally) -> [(String, String)] {
        var facts: [(String, String)] = []
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        let length = tally.deadline > tally.startsAt && tally.startsAt > 0
            ? Duration.seconds(Int(tally.deadline - tally.startsAt)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
            : nil
        switch tally.kind {
        case .poll:
            facts.append((String(localized: "Votes"), tally.total.formatted()))
            if tally.people > 0 { facts.append((String(localized: "Voters"), tally.people.formatted())) }
            facts.append((String(localized: "Choices per Viewer"), tally.multichoice ? String(localized: "Several") : String(localized: "One")))
            facts.append((String(localized: "Extra Votes"), tally.channelPointsCost > 0 ? String(localized: "\(tally.channelPointsCost) channel points each") : String(localized: "Off")))
            if let top = tally.topContributor { facts.append((String(localized: "Most Channel Points"), [top.name, top.amount.formatted()].dotted)) }
        case .prediction:
            facts.append((String(localized: "Points"), tally.total.formatted()))
            facts.append((String(localized: "Predictors"), tally.people.formatted()))
            if let creator = tally.createdBy { facts.append((String(localized: "Started by"), creator)) }
            if let top = tally.topContributor, top.amount > 0 { facts.append((String(localized: "Biggest Prediction"), [top.name, top.amount.formatted()].dotted)) }
        }
        if tally.startsAt > 0 { facts.append((String(localized: "Started"), Date(timeIntervalSince1970: tally.startsAt).formatted(time))) }
        if let length { facts.append((tally.kind == .poll ? String(localized: "Length") : String(localized: "Window"), length)) }
        if tally.deadline > 0 {
            let name = tally.kind == .poll
                ? (tally.phase == .open ? String(localized: "Ends") : String(localized: "Ended"))
                : (tally.phase == .open ? String(localized: "Locks") : String(localized: "Locked"))
            facts.append((name, Date(timeIntervalSince1970: tally.deadline).formatted(time)))
        }
        return facts
    }

    private func build() {
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 26),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            scroll.upAndDownOnly(),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
        ])

        kindLabel.font = .systemFont(ofSize: 11, weight: .heavy)
        kindLabel.textColor = Theme.primaryText
        kindLabel.insets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        kindLabel.layer.cornerRadius = 9
        kindLabel.layer.cornerCurve = .continuous
        kindLabel.clipsToBounds = true
        let topRow = UIStackView(arrangedSubviews: [kindLabel, UIView(), clock])
        topRow.axis = .horizontal
        topRow.alignment = .center

        titleLabel.font = .preferredFont(forTextStyle: .title2).withWeight(.bold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.textColor = Theme.primaryText
        titleLabel.accessibilityTraits = .header
        standingLabel.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        standingLabel.adjustsFontForContentSizeCategory = true
        standingLabel.textColor = Theme.secondaryText
        standingLabel.numberOfLines = 0

        chartCard.backgroundColor = Theme.surface
        chartCard.layer.cornerRadius = 16
        chartCard.layer.cornerCurve = .continuous
        chart.translatesAutoresizingMaskIntoConstraints = false
        chartCard.addSubview(chart)
        chartCaption.font = .preferredFont(forTextStyle: .caption1)
        chartCaption.adjustsFontForContentSizeCategory = true
        chartCaption.textColor = Theme.secondaryText
        chartCaption.numberOfLines = 0
        chartCaption.translatesAutoresizingMaskIntoConstraints = false
        chartCard.addSubview(chartCaption)
        NSLayoutConstraint.activate([
            chart.topAnchor.constraint(equalTo: chartCard.topAnchor, constant: 8),
            chart.leadingAnchor.constraint(equalTo: chartCard.leadingAnchor, constant: 4),
            chart.trailingAnchor.constraint(equalTo: chartCard.trailingAnchor, constant: -8),
            chart.heightAnchor.constraint(equalToConstant: 150),
            chartCaption.topAnchor.constraint(equalTo: chart.bottomAnchor, constant: 2),
            chartCaption.leadingAnchor.constraint(equalTo: chartCard.leadingAnchor, constant: 14),
            chartCaption.trailingAnchor.constraint(equalTo: chartCard.trailingAnchor, constant: -14),
            chartCaption.bottomAnchor.constraint(equalTo: chartCard.bottomAnchor, constant: -12),
        ])

        rowsHeader.font = .preferredFont(forTextStyle: .headline)
        rowsHeader.adjustsFontForContentSizeCategory = true
        rowsHeader.accessibilityTraits = .header
        rowsStack.axis = .vertical
        rowsStack.spacing = 8

        factsStack.axis = .vertical
        factsStack.backgroundColor = Theme.surface
        factsStack.layer.cornerRadius = 16
        factsStack.layer.cornerCurve = .continuous
        factsStack.isLayoutMarginsRelativeArrangement = true
        factsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)

        var twitch = UIButton.Configuration.filled()
        twitch.baseBackgroundColor = Theme.accent
        twitch.baseForegroundColor = Theme.onAccent
        twitch.cornerStyle = .large
        twitch.image = UIImage(systemName: "arrow.up.forward.app")
        twitch.imagePadding = 8
        twitch.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 16, bottom: 13, trailing: 16)
        twitchButton.configuration = twitch
        twitchButton.addAction(UIAction { [weak self] _ in self?.openTwitch() }, for: .touchUpInside)
        let note = UILabel()
        note.text = String(localized: "Twitch lets only its own apps vote and predict, so Embr shows every poll and prediction and takes you to Twitch to take part.")
        note.font = .preferredFont(forTextStyle: .footnote)
        note.adjustsFontForContentSizeCategory = true
        note.textColor = Theme.secondaryText
        note.numberOfLines = 0

        [topRow, titleLabel, standingLabel, chartCard, rowsHeader, rowsStack, factsStack, twitchButton, note].forEach(stack.addArrangedSubview)
        stack.setCustomSpacing(6, after: topRow)
        stack.setCustomSpacing(4, after: titleLabel)
        stack.setCustomSpacing(18, after: standingLabel)
        stack.setCustomSpacing(20, after: chartCard)
        stack.setCustomSpacing(8, after: rowsHeader)
        stack.setCustomSpacing(20, after: rowsStack)
        stack.setCustomSpacing(20, after: factsStack)
        stack.setCustomSpacing(8, after: twitchButton)
    }

    private func openTwitch() {
        guard let url = URL(string: "https://www.twitch.tv/\(channelLogin)") else { return }
        UIApplication.shared.open(url)
    }

    isolated deinit { ticker?.invalidate() }
}

/// A fact with its value at the end of the line, or under it in large letters, where the two have too little room beside each
/// other.
final class EventFactRow: UIStackView {
    private let valueLabel = UILabel()
    /// A plain view around the value: a stack that finds text of more than one line in everything it arranges holds each to
    /// an even share, and a long name took two lines beside a short value with room to spare.
    private let valueRoom = UIView()
    private lazy var wholeWords: NSLayoutConstraint = {
        let width = valueRoom.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
        width.priority = UILayoutPriority(950)
        return width
    }()

    init(_ name: String, _ value: String) {
        super.init(frame: .zero)
        let nameLabel = UILabel()
        nameLabel.text = name
        nameLabel.font = .preferredFont(forTextStyle: .subheadline)
        nameLabel.textColor = Theme.secondaryText
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.numberOfLines = 0
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(UILayoutPriority(900), for: .horizontal)
        valueLabel.text = value
        valueLabel.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        valueLabel.textColor = Theme.primaryText
        valueLabel.numberOfLines = 0
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueRoom.addSubview(valueLabel)
        addArrangedSubview(nameLabel)
        addArrangedSubview(valueRoom)
        NSLayoutConstraint.activate([
            valueLabel.topAnchor.constraint(equalTo: valueRoom.topAnchor), valueLabel.bottomAnchor.constraint(equalTo: valueRoom.bottomAnchor),
            valueLabel.leadingAnchor.constraint(equalTo: valueRoom.leadingAnchor), valueLabel.trailingAnchor.constraint(equalTo: valueRoom.trailingAnchor),
            wholeWords,
        ])
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        isAccessibilityElement = true
        accessibilityLabel = name
        accessibilityValue = value
        arrange()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (row: EventFactRow, _) in row.arrange() }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func arrange() {
        axis = traitCollection.stacksRows ? .vertical : .horizontal
        spacing = traitCollection.stacksRows ? 2 : 12
        valueLabel.textAlignment = traitCollection.stacksRows ? .natural : .right
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection).withWeight(.semibold)
        wholeWords.constant = WholeWords.longest(in: valueLabel.text ?? "", font: font)
    }
}
