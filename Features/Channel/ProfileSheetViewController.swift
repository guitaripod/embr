import UIKit
import EmbrCore
import MidgarCore

/// A streamer's profile as a sheet over whatever opened it, with room inside to read their encyclopedia article.
/// Watching them, their videos or a game they play closes the sheet and opens on the page behind it.
@MainActor
final class ProfileSheetViewController: UINavigationController {
    init(login: String, navigator: UINavigationController? = nil) {
        super.init(rootViewController: StreamerProfileViewController(login: login, navigator: navigator))
        navigationBar.prefersLargeTitles = false
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// Everything public about a streamer: banner and face, live now or when last live, followers, socials, schedule,
/// how they stream (days, start time, length, what they play), their most watched clips, the encyclopedia's article
/// about them, their subscriber emotes and their About panels. Built from Twitch, its GQL and Grokipedia.
@MainActor
final class StreamerProfileViewController: UIViewController {
    private let login: String
    private weak var navigator: UINavigationController?
    private let loader: DetailLoader
    private let images: ImageLoading
    private let page = DetailPageView()
    private let hero = DetailHeroView(poster: .avatar, aspect: 2.5)
    private let supporterTag = SupporterTag()
    private var data: StreamerPageData
    private var loadTask: Task<Void, Never>?
    private var shownImages: [ObjectIdentifier: URL] = [:]
    private let nameBar = ProfileNameBar()
    private var panelPictures: [URL: UIImage] = [:]
    private var panelTask: Task<Void, Never>?
    private var arePanelsReady = false
    private var panelWidth: CGFloat = 0
    private static let panelLimit = 20
    private static let panelPatience: Duration = .seconds(5)

    init(login: String, navigator: UINavigationController?, loader: DetailLoader = .shared, images: ImageLoading = AppContainer.shared.images) {
        self.login = login.lowercased()
        self.navigator = navigator
        self.loader = loader
        self.images = images
        data = StreamerPageData(login: login.lowercased())
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        loadTask?.cancel()
        panelTask?.cancel()
    }

    override func loadView() { view = page }

    override func viewDidLoad() {
        super.viewDidLoad()
        page.heroSlot.addArrangedSubview(hero)
        page.logName = "streamer page \(login)"
        hero.titleLabel.text = data.displayName
        hero.subtitleLabel.text = "@\(login)"
        nameBar.install(over: page) { [weak self] in self?.page.scrollToTop() }
        page.onScroll = { [weak self] scrollView in self?.scrolled(scrollView) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.page.setBlocks(self.blocks())
        }
        render(data)
        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.loader.loadStreamer(login: self.login) { [weak self] data in self?.render(data) }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("profile")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard arePanelsReady, page.contentWidth != panelWidth else { return }
        panelWidth = page.contentWidth
        page.setBlocks(blocks())
    }

    private func scrolled(_ scrollView: UIScrollView) {
        let nameBottom = hero.convert(hero.titleLabel.frame, from: hero.titleLabel.superview).maxY
        nameBar.setShown(scrollView.contentOffset.y + ProfileNameBar.height > nameBottom)
    }

    private func render(_ next: StreamerPageData) {
        data = next
        renderHero()
        loadPanelPictures()
        page.setBlocks(blocks())
    }

    /// Loads every panel's picture before the panels are drawn, so the wall is laid out once at its true shapes. After
    /// a few seconds it goes up with the pictures that came, and once more when the slow ones have.
    private func loadPanelPictures() {
        guard panelTask == nil, !arePanelsReady, data.profile != nil || data.finished else { return }
        let urls = Set(panels.compactMap(\.imageURL))
        guard !urls.isEmpty else {
            showPanels()
            return
        }
        let images = images
        let scale = traitCollection.displayScale
        panelTask = Task { [weak self] in
            let patience = Task { [weak self] in
                try await Task.sleep(for: Self.panelPatience)
                self?.showPanels()
            }
            await withTaskGroup(of: (URL, UIImage?).self) { group in
                for url in urls { group.addTask { (url, await images.stillImage(for: url, targetScale: scale)) } }
                for await (url, picture) in group { self?.panelPictures[url] = picture }
            }
            patience.cancel()
            guard !Task.isCancelled else { return }
            self?.showPanels()
        }
    }

    private func showPanels() {
        arePanelsReady = true
        panelWidth = page.contentWidth
        page.setBlocks(blocks())
    }

    private var panels: [StreamerProfile.Panel] {
        Array((data.profile?.panels ?? []).prefix(Self.panelLimit))
    }

    private func renderHero() {
        let profile = data.profile
        hero.titleLabel.text = data.displayName
        var subtitle = ["@\(login)"]
        if let followers = profile?.followers { subtitle.append(String(localized: "\(DetailStyle.compactNumber(followers)) followers")) }
        hero.subtitleLabel.text = subtitle.joined(separator: " · ")
        var badges: [UIView] = []
        if let live = profile?.live {
            badges.append(DetailBadge(text: String(localized: "LIVE · \(DetailStyle.compactNumber(live.viewers))"), symbol: "dot.radiowaves.left.and.right", color: .systemRed, filled: true))
        }
        let type = profile.map { $0.isPartner ? "partner" : ($0.isAffiliate ? "affiliate" : "") } ?? data.user?.broadcasterType ?? ""
        if type == "partner" { badges.append(DetailBadge(text: String(localized: "Partner"), symbol: "checkmark.seal.fill", color: .systemPurple)) }
        if type == "affiliate" { badges.append(DetailBadge(text: String(localized: "Affiliate"), color: .systemPurple)) }
        if let id = data.id {
            supporterTag.show(userID: id)
            if !supporterTag.isHidden { badges.append(supporterTag) }
        }
        hero.setBadges(badges)
        let socials = profile?.socials ?? []
        hero.chips.setChips(socials.map(\.title)) { [weak self] index in self?.openWebLink(socials[index].url) }
        nameBar.show(name: data.displayName, isLive: profile?.live != nil)
        if let hex = profile?.colorHex, let color = UIColor(profileHex: hex) {
            hero.backdrop.backgroundColor = color.withAlphaComponent(0.55)
        }
        setImage(of: hero.poster, to: profile?.avatarURL ?? data.user?.profileImageURL)
        setImage(of: nameBar.avatar, to: profile?.avatarURL ?? data.user?.profileImageURL)
        setImage(of: hero.backdrop, to: profile?.bannerURL)
        hero.accessibilityElements = [hero.titleLabel, hero.subtitleLabel, hero.badges, hero.chips]
    }

    private func setImage(of view: UIImageView, to url: URL?) {
        let key = ObjectIdentifier(view)
        guard let url, shownImages[key] != url else { return }
        shownImages[key] = url
        if let cached = images.cachedImage(for: url) {
            view.image = cached
            return
        }
        let scale = traitCollection.displayScale
        Task { [weak self, weak view] in
            let image = await self?.images.image(for: url, targetScale: scale)
            guard let view, let image, self?.shownImages[key] == url else { return }
            UIView.transition(with: view, duration: 0.3, options: .transitionCrossDissolve) { view.image = image }
        }
    }

    /// The page's sections in order, each signed with the parts of the data it shows.
    private func blocks() -> [DetailBlock] {
        if data.failed {
            return [DetailBlock("failed", "") {
                let label = DetailStyle.label(.body, size: 16, weight: .regular, color: Theme.secondaryText, lines: 0)
                label.text = String(localized: "Couldn't load this profile.")
                label.textAlignment = .center
                return label
            }]
        }
        let profile = data.profile.map { "\($0.id)/\($0.followers ?? -1)/\($0.live?.viewers ?? -1)" } ?? (data.user?.id ?? "-")
        let bio = data.profile?.bio ?? data.user?.description ?? ""
        let sections = [
            DetailBlock("actions", profile) { [unowned self] in actionRow() },
            DetailBlock("live", profile) { [unowned self] in liveSection() },
            DetailBlock("stats", profile) { [unowned self] in statGrid() },
            DetailBlock("about", bio) { bio.isEmpty ? nil : DetailSection(title: String(localized: "About"), content: [ExpandableText(bio, lines: 4)]) },
            DetailBlock("schedule", data.schedule.map(\.id).joined(separator: ",")) { [unowned self] in scheduleSection() },
            DetailBlock("habits", profile) { [unowned self] in habitsSection() },
            DetailBlock("clips", data.clips.map(\.id).joined(separator: ",")) { [unowned self] in data.clips.isEmpty ? nil : clipsSection() },
            DetailBlock("article", data.article?.slug ?? "-") { [unowned self] in data.article.map { ArticleTeaser.section($0, from: self) } },
            DetailBlock("emotes", profile) { [unowned self] in emotesSection() },
        ]
        let foot = DetailBlock("foot", isComplete ? (data.article == nil ? "twitch" : "grokipedia") : "loading") { [unowned self] in footer() }
        return sections + panelBlocks() + [foot]
    }

    private var isComplete: Bool { data.finished && arePanelsReady }

    private var panelsSignature: String {
        let size = traitCollection.preferredContentSizeCategory.rawValue
        return "\(panels.map(\.id).joined(separator: ",")) \(panelPictures.count) \(Int(panelWidth)) \(size)"
    }

    private func footer() -> UIView {
        guard isComplete else {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            return spinner
        }
        var sources = ["Twitch"]
        if data.article != nil { sources.append("Grokipedia") }
        return SourceFootnote(String(localized: "Data from \(sources.formatted(.list(type: .and)))"))
    }

    private func actionRow() -> UIView {
        let live = data.profile?.live != nil
        var watch = UIButton.Configuration.filled()
        watch.title = live ? String(localized: "Watch Live") : String(localized: "Channel")
        watch.image = UIImage(systemName: live ? "play.fill" : "tv")
        watch.imagePadding = 8
        watch.cornerStyle = .large
        watch.buttonSize = .large
        watch.baseBackgroundColor = live ? .systemRed : Theme.accent
        watch.baseForegroundColor = live ? .white : Theme.onAccent
        let watchButton = UIButton(configuration: watch)
        watchButton.addAction(UIAction { [weak self] _ in self?.openChannel() }, for: .touchUpInside)
        var videos = UIButton.Configuration.gray()
        videos.title = String(localized: "Videos")
        videos.image = UIImage(systemName: "film.stack")
        videos.imagePadding = 8
        videos.cornerStyle = .large
        videos.buttonSize = .large
        videos.baseForegroundColor = Theme.primaryText
        let videosButton = UIButton(configuration: videos)
        videosButton.addAction(UIAction { [weak self] _ in self?.openVideos() }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: showsWatch ? [watchButton, videosButton] : [videosButton])
        row.spacing = 10
        row.distribution = .fillEqually
        row.isHidden = navigator == nil
        let actions = UIStackView(arrangedSubviews: [row, shareButton()])
        actions.spacing = 10
        actions.isHidden = data.id == nil
        return actions
    }

    private func shareButton() -> UIView {
        var share = UIButton.Configuration.gray()
        share.image = UIImage(systemName: "square.and.arrow.up")
        share.cornerStyle = .large
        share.buttonSize = .large
        share.baseForegroundColor = Theme.primaryText
        let button = UIButton(configuration: share)
        button.accessibilityLabel = String(localized: "Share", comment: "Clip feed button")
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, let id = self.data.id else { return }
            let page = SharePage.channel(id: id, login: self.login, name: self.data.displayName, artwork: self.data.profile?.avatarURL ?? self.data.user?.profileImageURL)
            ShareSheet.present(page, from: self, anchor: button)
        }, for: .touchUpInside)
        return button
    }

    /// Whether the page behind the sheet is someone else's: on their own channel page the button would only close the sheet.
    private var showsWatch: Bool {
        guard let channel = navigator?.topViewController as? ChannelViewController else { return true }
        return channel.channelLogin.lowercased() != login
    }

    private func liveSection() -> UIView? {
        guard let live = data.profile?.live else { return nil }
        var facts: [(String, String)] = []
        if !live.title.isEmpty { facts.append((String(localized: "Title"), live.title)) }
        if !live.gameName.isEmpty, live.gameID.isEmpty { facts.append((String(localized: "Playing"), live.gameName)) }
        if let started = live.startedAt {
            facts.append((String(localized: "Live for"), DetailStyle.hours(Date().timeIntervalSince(started))))
        }
        facts.append((String(localized: "Watching"), live.viewers.formatted()))
        var content: [UIView] = [FactList(facts)]
        if !live.gameID.isEmpty {
            content.append(DetailLinkButton(title: live.gameName, subtitle: String(localized: "About the game"), symbol: "gamecontroller") { [weak self] in
                self?.openGame(id: live.gameID, name: live.gameName)
            })
        }
        return DetailSection(title: String(localized: "Live Now"), content: content)
    }

    private func statGrid() -> UIView? {
        var stats: [StatGrid.Stat] = []
        if let created = data.profile?.createdAt ?? data.user?.createdAt {
            let years = Calendar.current.dateComponents([.year], from: created, to: Date()).year ?? 0
            stats.append(.init(value: created.formatted(.dateTime.year()), caption: years > 0 ? String(localized: "On Twitch \(years) years") : String(localized: "Joined Twitch"), symbol: "calendar"))
        }
        if data.profile?.live == nil, let last = data.profile?.lastLiveAt {
            stats.append(.init(value: last.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)), caption: String(localized: "Last Live"), symbol: "clock"))
        }
        if let habits = data.habits {
            stats.append(.init(value: DetailStyle.hours(habits.averageLength), caption: String(localized: "Average Stream"), symbol: "timer"))
            stats.append(.init(value: habits.perWeek.formatted(.number.precision(.fractionLength(0...1))), caption: String(localized: "Streams a Week"), symbol: "chart.bar.fill"))
            stats.append(.init(value: DetailStyle.hours(habits.longest), caption: String(localized: "Longest Recent Stream"), symbol: "flame.fill", color: .systemOrange))
        }
        if let language = data.profile?.language, !language.isEmpty, let name = Locale.current.localizedString(forLanguageCode: language) {
            stats.append(.init(value: name.capitalized(with: .current), caption: String(localized: "Streams In"), symbol: "globe"))
        }
        return stats.isEmpty ? nil : StatGrid.make(stats)
    }

    private func scheduleSection() -> UIView? {
        let segments = data.schedule.prefix(5)
        guard !segments.isEmpty else { return nil }
        let facts = segments.map { segment -> (String, String) in
            let when = segment.startTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
            let what = [segment.title, segment.categoryName ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return (when, what.isEmpty ? String(localized: "Stream") : what)
        }
        return DetailSection(title: String(localized: "Schedule"), content: [FactList(facts)])
    }

    private func habitsSection() -> UIView? {
        guard let habits = data.habits else { return nil }
        var content: [UIView] = []
        var lines: [String] = []
        if let hour = habits.usualStartHour {
            let start = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
            lines.append(String(localized: "Usually goes live around \(start.formatted(date: .omitted, time: .shortened)) your time."))
        }
        let streams = String(localized: "\(habits.broadcasts) streams")
        let hours = String(localized: "\(Int(habits.totalHours.rounded())) hours")
        let days = String(localized: "\(habits.spanDays) days")
        lines.append(String(localized: "\(streams) and \(hours) in the last \(days).", comment: "How They Stream: e.g. 50 streams and 126 hours in the last 307 days"))
        let summary = DetailStyle.label(.subheadline, size: 15, weight: .regular, color: Theme.secondaryText, lines: 0)
        summary.text = lines.joined(separator: " ")
        content.append(WeekdayBars(counts: habits.weekdays))
        content.append(summary)
        if !habits.categories.isEmpty {
            let heading = DetailStyle.label(.headline, size: 16, weight: .semibold)
            heading.text = String(localized: "Most Streamed")
            content.append(heading)
            for category in habits.categories {
                let percent = Int((category.share * 100).rounded())
                let row = BarRow(
                    title: category.name,
                    value: "\(DetailStyle.hours(category.hours * 3600)) · \(percent)%",
                    fraction: CGFloat(category.share),
                    onTap: category.id.isEmpty ? nil : { [weak self] in self?.openGame(id: category.id, name: category.name) }
                )
                content.append(row)
            }
        }
        let stack = UIStackView(arrangedSubviews: content)
        stack.axis = .vertical
        stack.spacing = 14
        return DetailSection(title: String(localized: "How They Stream"), content: [stack])
    }

    private func clipsSection() -> UIView {
        let clips = data.clips
        let images = images
        let titles = clips.prefix(12).map(\.title)
        let rail = RailView(Array(clips.prefix(12)), size: { RailTile.size(width: 220, aspect: 16 / 9, titles: titles, subtitle: true) }) { [weak self] index, clip in
            let tile = RailTile(
                .init(title: clip.title, subtitle: String(localized: "\(DetailStyle.compactNumber(clip.viewCount)) views"), imageURL: clip.thumbnailURL, symbol: "play.fill"),
                width: 220, aspect: 16 / 9, images: images
            )
            tile.onTap = { self?.present(ClipFeedViewController(clips: clips, startIndex: index, pager: nil), animated: true) }
            return tile
        }
        return DetailSection(title: String(localized: "Most Watched Clips"), content: [rail])
    }

    private func emotesSection() -> UIView? {
        let emotes = data.profile?.emotes ?? []
        guard !emotes.isEmpty else { return nil }
        let dark = traitCollection.userInterfaceStyle != .light
        let rail = RailView(emotes, size: { CGSize(width: 44, height: 44) }, spacing: 10) { [weak self] _, emote in
            let image = UIImageView()
            image.contentMode = .scaleAspectFit
            image.translatesAutoresizingMaskIntoConstraints = false
            image.widthAnchor.constraint(equalToConstant: 44).isActive = true
            image.heightAnchor.constraint(equalToConstant: 44).isActive = true
            image.isAccessibilityElement = true
            image.accessibilityLabel = emote.token
            image.accessibilityIgnoresInvertColors = true
            self?.setImage(of: image, to: emote.imageURL(dark: dark))
            return image
        }
        let note = DetailStyle.label(.caption1, size: 12, weight: .regular, color: Theme.secondaryText)
        note.text = String(localized: "\(emotes.count) emotes for subscribers")
        return DetailSection(title: String(localized: "Subscriber Emotes"), content: [rail, note])
    }

    /// The panels, one row of the page for each band of their wall, the first under the section's title.
    private func panelBlocks() -> [DetailBlock] {
        guard arePanelsReady, panelWidth > 0 else { return [] }
        let shown = panels.filter { $0.hasWords || $0.imageURL.flatMap { panelPictures[$0] } != nil }
        let isLarge = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let wall = PanelWall(shown, pictures: panelPictures, width: panelWidth, singleColumn: isLarge) { [weak self] url in self?.openWebLink(url) }
        let signature = panelsSignature
        return wall.bands.enumerated().map { index, band in
            let gap = index == wall.bands.count - 1 ? DetailStyle.sectionSpacing : PanelWall.gap
            return DetailBlock("panels.\(index)", signature, gap: gap) {
                index == 0 ? DetailSection(title: String(localized: "Panels"), content: [wall.view(of: band)]) : wall.view(of: band)
            }
        }
    }

    private func openChannel() {
        guard let id = data.id else { return }
        let live = data.profile?.live
        let channel = ChannelInfo(
            id: id,
            broadcasterLogin: login,
            broadcasterName: data.displayName,
            gameID: live?.gameID ?? "",
            gameName: live?.gameName ?? "",
            title: live?.title ?? data.profile?.lastTitle ?? "",
            language: data.profile?.language ?? "",
            isLive: live != nil
        )
        let navigator = navigator
        guard showsWatch else {
            dismiss(animated: true)
            return
        }
        dismiss(animated: true) {
            navigator?.pushViewController(ChannelViewController(channel: channel), animated: true)
        }
    }

    private func openVideos() {
        guard let id = data.id else { return }
        let name = data.displayName
        let navigator = navigator
        dismiss(animated: true) {
            navigator?.pushViewController(ChannelVideosViewController(broadcasterID: id, channelName: name), animated: true)
        }
    }

    private func openGame(id: String, name: String) {
        let category = GameCategory(id: id, name: name, boxArtURLTemplate: "")
        guard let navigator else {
            navigationController?.setNavigationBarHidden(false, animated: true)
            navigationController?.pushViewController(GameDetailViewController(category: category), animated: true)
            return
        }
        dismiss(animated: true) {
            navigator.pushViewController(GameDetailViewController(category: category), animated: true)
        }
    }
}

/// The streamer's face and name along the top of the sheet once the page has scrolled past them, so what scrolls by goes
/// under a bar and not under the grabber. A tap goes back to the top.
@MainActor
private final class ProfileNameBar: UIVisualEffectView {
    static let height: CGFloat = 60
    let avatar = UIImageView()
    private let name = DetailStyle.label(.headline, size: 16, weight: .semibold)
    private let live = UIView()
    private var isShown = false

    init() {
        super.init(effect: UIBlurEffect(style: .systemChromeMaterial))
        alpha = 0
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        avatar.backgroundColor = Theme.surfaceElevated
        avatar.layer.cornerRadius = 14
        avatar.accessibilityIgnoresInvertColors = true
        name.maximumContentSizeCategory = .accessibilityMedium
        live.backgroundColor = Theme.liveDot
        live.layer.cornerRadius = 4
        let row = UIStackView(arrangedSubviews: [avatar, name, live])
        row.spacing = 8
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        contentView.addSubview(line)
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 28),
            avatar.heightAnchor.constraint(equalToConstant: 28),
            live.widthAnchor.constraint(equalToConstant: 8),
            live.heightAnchor.constraint(equalToConstant: 8),
            row.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -9),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: DetailStyle.gutter),
            line.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            line.heightAnchor.constraint(equalToConstant: 1 / max(UITraitCollection.current.displayScale, 1)),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func install(over page: UIView, onTap: @escaping () -> Void) {
        translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(self)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: page.topAnchor),
            leadingAnchor.constraint(equalTo: page.leadingAnchor),
            trailingAnchor.constraint(equalTo: page.trailingAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
        ])
        addGestureRecognizer(TapRecognizer(onTap))
    }

    func show(name text: String, isLive: Bool) {
        name.text = text
        live.isHidden = !isLive
    }

    func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        isUserInteractionEnabled = shown
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.alpha = shown ? 1 : 0 }
    }
}

private extension UIColor {
    convenience init?(profileHex hex: String) {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}
