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

    isolated deinit { loadTask?.cancel() }

    override func loadView() { view = page }

    override func viewDidLoad() {
        super.viewDidLoad()
        page.heroSlot.addArrangedSubview(hero)
        page.logName = "streamer page \(login)"
        hero.titleLabel.text = data.displayName
        hero.subtitleLabel.text = "@\(login)"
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

    private func render(_ next: StreamerPageData) {
        data = next
        renderHero()
        page.setBlocks(blocks())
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
        hero.chips.setChips(socials.map(\.title)) { [weak self] title in
            guard let url = socials.first(where: { $0.title == title })?.url else { return }
            self?.openWebLink(url)
        }
        if let hex = profile?.colorHex, let color = UIColor(profileHex: hex) {
            hero.backdrop.backgroundColor = color.withAlphaComponent(0.55)
        }
        setImage(of: hero.poster, to: profile?.avatarURL ?? data.user?.profileImageURL)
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
        return [
            DetailBlock("actions", profile) { [unowned self] in actionRow() },
            DetailBlock("live", profile) { [unowned self] in liveSection() },
            DetailBlock("stats", profile) { [unowned self] in statGrid() },
            DetailBlock("about", bio) { bio.isEmpty ? nil : DetailSection(title: String(localized: "About"), content: [ExpandableText(bio, lines: 4)]) },
            DetailBlock("schedule", data.schedule.map(\.id).joined(separator: ",")) { [unowned self] in scheduleSection() },
            DetailBlock("habits", profile) { [unowned self] in habitsSection() },
            DetailBlock("clips", data.clips.map(\.id).joined(separator: ",")) { [unowned self] in data.clips.isEmpty ? nil : clipsSection() },
            DetailBlock("article", data.article?.slug ?? "-") { [unowned self] in data.article.map { ArticleTeaser.section($0, from: self) } },
            DetailBlock("emotes", profile) { [unowned self] in emotesSection() },
            DetailBlock("panels", profile) { [unowned self] in panelsSection() },
            DetailBlock("foot", data.finished ? (data.article == nil ? "twitch" : "grokipedia") : "loading") { [unowned self] in footer() },
        ]
    }

    private func footer() -> UIView {
        guard data.finished else {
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
        let watchButton = Self.rowButton(watch)
        watchButton.addAction(UIAction { [weak self] _ in self?.openChannel() }, for: .touchUpInside)
        var videos = UIButton.Configuration.gray()
        videos.title = String(localized: "Videos")
        videos.image = UIImage(systemName: "film.stack")
        videos.imagePadding = 8
        videos.cornerStyle = .large
        videos.buttonSize = .large
        videos.baseForegroundColor = Theme.primaryText
        let videosButton = Self.rowButton(videos)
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

    /// A button that shares a narrow row with others: slim at its sides, and its word gets smaller rather than being broken.
    private static func rowButton(_ wanted: UIButton.Configuration) -> UIButton {
        var configuration = wanted
        configuration.contentInsets.leading = 10
        configuration.contentInsets.trailing = 10
        configuration.titleLineBreakMode = .byTruncatingTail
        let button = UIButton(configuration: configuration)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        return button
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
        if !live.gameName.isEmpty { facts.append((String(localized: "Playing"), live.gameName)) }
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
        if let followers = data.profile?.followers {
            stats.append(.init(value: DetailStyle.compactNumber(followers), caption: String(localized: "Followers"), symbol: "heart.fill", color: .systemPink))
        }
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
            let top = habits.categories.first?.share ?? 1
            for category in habits.categories {
                let percent = Int((category.share * 100).rounded())
                let row = BarRow(
                    title: category.name,
                    value: "\(DetailStyle.hours(category.hours * 3600)) · \(percent)%",
                    fraction: CGFloat(category.share / max(top, 0.0001)),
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
        let rail = RailView(Array(clips.prefix(12)), size: { RailTile.size(width: 220, aspect: 16 / 9, subtitle: true) }) { [weak self] index, clip in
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
        let rail = RailView(Array(emotes.prefix(60)), size: { CGSize(width: 44, height: 44) }, spacing: 10) { [weak self] _, emote in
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

    private func panelsSection() -> UIView? {
        let panels = data.profile?.panels ?? []
        guard !panels.isEmpty else { return nil }
        let cards = panels.prefix(20).map { PanelCard(panel: $0, images: images) { [weak self] url in self?.openWebLink(url) } as UIView }
        return DetailSection(title: String(localized: "Panels"), content: [AdaptiveGrid(cards, compactColumns: 1, regularColumns: 2, spacing: 12, rowAlignment: .top)])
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

/// One of a streamer's About panels: its picture at its own shape, its title and text, opening its link when tapped.
@MainActor
private final class PanelCard: UIControl {
    private let image = UIImageView()
    private var aspect: NSLayoutConstraint?
    private let link: URL?
    private let onOpen: (URL) -> Void

    init(panel: StreamerProfile.Panel, images: ImageLoading, onOpen: @escaping (URL) -> Void) {
        link = panel.linkURL
        self.onOpen = onOpen
        super.init(frame: .zero)
        let card = DetailStyle.card()
        card.isUserInteractionEnabled = false
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        image.contentMode = .scaleAspectFit
        image.isHidden = panel.imageURL == nil
        image.accessibilityIgnoresInvertColors = true
        let title = DetailStyle.label(.headline, size: 16, weight: .semibold, lines: 0)
        title.text = panel.title
        title.isHidden = panel.title.isEmpty
        let text = DetailStyle.label(.subheadline, size: 15, weight: .regular, color: Theme.secondaryText, lines: 0)
        text.text = Grokipedia.plainText(panel.text)
        text.isHidden = panel.text.isEmpty
        let words = UIStackView(arrangedSubviews: [title, text])
        words.axis = .vertical
        words.spacing = 4
        words.isLayoutMarginsRelativeArrangement = true
        words.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        words.isHidden = title.isHidden && text.isHidden
        let stack = UIStackView(arrangedSubviews: [image, words])
        stack.axis = .vertical
        stack.spacing = 10
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: panel.imageURL == nil ? 12 : 0, leading: 0, bottom: words.isHidden ? 0 : 12, trailing: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        let ratio = image.heightAnchor.constraint(equalTo: image.widthAnchor, multiplier: 0.3)
        aspect = ratio
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            ratio,
        ])
        isAccessibilityElement = true
        accessibilityLabel = [panel.title, Grokipedia.plainText(panel.text)].filter { !$0.isEmpty }.joined(separator: ", ")
        if accessibilityLabel?.isEmpty != false { accessibilityLabel = panel.linkURL?.host() }
        accessibilityTraits = link == nil ? .staticText : .link
        addAction(UIAction { [weak self] _ in
            guard let self, let link = self.link else { return }
            Haptics.selection()
            self.onOpen(link)
        }, for: .touchUpInside)
        if let url = panel.imageURL {
            let scale = UITraitCollection.current.displayScale
            Task { [weak self] in
                guard let loaded = await images.stillImage(for: url, targetScale: scale), let self else { return }
                self.image.image = loaded
                guard loaded.size.width > 0 else { return }
                self.aspect?.isActive = false
                self.aspect = self.image.heightAnchor.constraint(equalTo: self.image.widthAnchor, multiplier: min(loaded.size.height / loaded.size.width, 2))
                self.aspect?.isActive = true
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            guard link != nil else { return }
            UIView.animate(withDuration: 0.15) { self.alpha = self.isHighlighted ? 0.6 : 1 }
        }
    }
}

private extension UIColor {
    convenience init?(profileHex hex: String) {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}
