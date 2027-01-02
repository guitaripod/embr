import UIKit
import AVKit
import EmbrCore
import MidgarCore

/// A game's page: its art, who is streaming it now, what critics and players think, trailers, the encyclopedia's
/// article, screenshots, how long it takes to beat, the facts, the week's clips, its expansions and games like it.
/// Built from Twitch, IGDB, Steam, SteamSpy and Grokipedia, each section appearing as its source answers.
@MainActor
final class GameDetailViewController: UIViewController {
    private let category: GameCategory
    private let loader: DetailLoader
    private let images: ImageLoading
    private let page = DetailPageView()
    private let hero = DetailHeroView(poster: .cover, aspect: 16 / 9)
    private var data: GamePageData
    private var loadTask: Task<Void, Never>?

    init(category: GameCategory, loader: DetailLoader = .shared, images: ImageLoading = AppContainer.shared.images) {
        self.category = category
        self.loader = loader
        self.images = images
        data = GamePageData(category: category)
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
        hidesBottomBarWhenPushed = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { loadTask?.cancel() }

    override func loadView() { view = page }

    override func viewDidLoad() {
        super.viewDidLoad()
        page.setHero(hero)
        page.logName = "game page \(category.id)"
        page.onScroll = { [weak self] scrollView in self?.scrolled(scrollView) }
        setContentScrollView(page.scrollView)
        let transparent = UINavigationBarAppearance()
        transparent.configureWithTransparentBackground()
        navigationItem.scrollEdgeAppearance = transparent
        navigationItem.compactScrollEdgeAppearance = transparent
        render(data)
        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.loader.loadGame(self.category) { [weak self] data in self?.render(data) }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("game")
    }

    private func scrolled(_ scrollView: UIScrollView) {
        let titleBottom = hero.convert(hero.titleLabel.frame, from: hero.titleLabel.superview).maxY
        let shows = scrollView.contentOffset.y + view.safeAreaInsets.top > titleBottom
        let wanted = shows ? data.name : nil
        if navigationItem.title != wanted { navigationItem.title = wanted }
    }

    private func render(_ next: GamePageData) {
        data = next
        renderHero()
        page.setBlocks(blocks())
        offerShare()
    }

    /// The category's page goes by a word only Twitch knows, so sharing waits for Twitch's answer.
    private func offerShare() {
        guard navigationItem.rightBarButtonItem == nil, let slug = data.twitch?.slug, !slug.isEmpty else { return }
        let item = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"))
        item.accessibilityLabel = String(localized: "Share", comment: "Clip feed button")
        item.primaryAction = UIAction(image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak item] _ in
            guard let self else { return }
            ShareSheet.present(.category(slug: slug, name: self.data.name, artwork: self.posterURL), from: self, anchor: item)
        }
        navigationItem.rightBarButtonItem = item
    }

    private func renderHero() {
        hero.titleLabel.text = data.name
        var subtitle: [String] = []
        if let release = data.igdb?.firstRelease { subtitle.append(release.formatted(.dateTime.year())) }
        if let developer = data.igdb?.developers.first { subtitle.append(developer) }
        hero.subtitleLabel.text = subtitle.dotted
        hero.subtitleLabel.isHidden = subtitle.isEmpty
        var badges: [UIView] = []
        if let viewers = data.twitch?.viewers ?? (data.liveStreams.isEmpty ? nil : data.liveStreams.reduce(0) { $0 + $1.viewerCount }), viewers > 0 {
            badges.append(DetailBadge(text: Counted.watching(viewers), symbol: "dot.radiowaves.left.and.right", color: .systemRed, filled: true))
        }
        if let critic = data.igdb?.criticScore {
            badges.append(DetailBadge(text: "\(Int(critic.rounded()))", symbol: "star.fill", color: .systemYellow))
        }
        hero.setBadges(badges)
        let chips = ((data.igdb?.genres ?? []) + (data.igdb?.themes ?? [])).uniquedForChips()
        hero.chips.setChips(Array((chips.isEmpty ? data.twitch?.tags ?? [] : chips).prefix(8)))
        setImage(of: hero.poster, to: posterURL)
        setImage(of: hero.backdrop, to: backdropURL)
        hero.accessibilityElements = [hero.titleLabel, hero.subtitleLabel, hero.badges, hero.chips]
    }

    private var posterURL: URL? {
        if let id = data.igdb?.coverImageID { return IGDBGameDetail.imageURL(id, size: "cover_big_2x") }
        if !category.boxArtURLTemplate.isEmpty { return category.boxArtURL(width: 285, height: 380) }
        return URL(string: "https://static-cdn.jtvnw.net/ttv-boxart/\(category.id)-285x380.jpg")
    }

    private var backdropURL: URL? {
        if let id = data.igdb?.backdropImageID { return IGDBGameDetail.imageURL(id, size: "1080p") }
        if let background = data.steam?.backgroundURL { return background }
        if let stream = data.liveStreams.first { return stream.thumbnailURL(width: 1280, height: 720) }
        return nil
    }

    private var shownImages: [ObjectIdentifier: URL] = [:]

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
        let igdb = data.igdb.map { String($0.igdbID) } ?? "-"
        let steam = data.steam.map { String($0.appID) } ?? "-"
        let reviews = data.reviews.map { String($0.total) } ?? "-"
        let twitch = data.twitch.map { "\($0.viewers)/\($0.channels)/\($0.followers)" } ?? "-"
        let article = data.article?.slug ?? "-"
        return [
            DetailBlock("actions", "\(igdb)|\(steam)") { [unowned self] in actionRow() },
            DetailBlock("stats", "\(twitch)|\(data.steamPlayers ?? -1)") { [unowned self] in statGrid() },
            DetailBlock("live", data.liveStreams.map(\.id).joined(separator: ",")) { [unowned self] in data.liveStreams.isEmpty ? nil : liveSection() },
            DetailBlock("ratings", "\(igdb)|\(steam)|\(reviews)") { [unowned self] in ratingsSection() },
            DetailBlock("trailers", "\(igdb)|\(steam)") { [unowned self] in trailersSection() },
            DetailBlock("about", "\(igdb)|\(steam)|\(twitch)") { [unowned self] in aboutSection() },
            DetailBlock("article", article) { [unowned self] in data.article.map { ArticleTeaser.section($0, from: self) } },
            DetailBlock("screenshots", igdb) { [unowned self] in screenshotsSection() },
            DetailBlock("timeToBeat", igdb) { [unowned self] in timeToBeatSection() },
            DetailBlock("facts", "\(igdb)|\(steam)|\(reviews)") { [unowned self] in factsSection() },
            DetailBlock("clips", data.clips.map(\.id).joined(separator: ",")) { [unowned self] in data.clips.isEmpty ? nil : clipsSection() },
            DetailBlock("expansions", igdb) { [unowned self] in relatedSection(title: String(localized: "Expansions"), games: data.igdb?.expansions ?? []) },
            DetailBlock("similar", igdb) { [unowned self] in relatedSection(title: String(localized: "Games Like This"), games: data.igdb?.similar ?? []) },
            DetailBlock("links", "\(igdb)|\(article)|\(data.finished)") { [unowned self] in linksSection() },
            DetailBlock("foot", data.finished ? sourcesLine() : "loading") { [unowned self] in footer() },
        ]
    }

    private func footer() -> UIView {
        guard data.finished else {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            return spinner
        }
        return SourceFootnote(sourcesLine())
    }

    private func sourcesLine() -> String {
        var sources = ["Twitch"]
        if data.igdb != nil { sources.append("IGDB.com") }
        if data.steam != nil || data.steamPlayers != nil { sources.append("Steam") }
        if data.reviews != nil { sources.append("SteamSpy") }
        if data.article != nil { sources.append("Grokipedia") }
        return String(localized: "Data from \(sources.formatted(.list(type: .and)))")
    }

    private func actionRow() -> UIView {
        var watch = UIButton.Configuration.filled()
        watch.title = String(localized: "Watch Live")
        watch.image = UIImage(systemName: "play.fill")
        watch.imagePadding = 8
        watch.cornerStyle = .large
        watch.baseBackgroundColor = Theme.accent
        watch.baseForegroundColor = Theme.onAccent
        watch.buttonSize = .large
        let watchButton = UIButton.sharingRow(watch)
        watchButton.addAction(UIAction { [weak self] _ in self?.watchLive() }, for: .touchUpInside)
        let row = UIStackView(arrangedSubviews: [watchButton])
        row.spacing = 10
        row.distribution = .fillEqually
        if let trailer = data.steam?.trailers.first {
            var config = UIButton.Configuration.gray()
            config.title = String(localized: "Trailer")
            config.image = UIImage(systemName: "film")
            config.imagePadding = 8
            config.cornerStyle = .large
            config.buttonSize = .large
            config.baseForegroundColor = Theme.primaryText
            let button = UIButton.sharingRow(config)
            button.addAction(UIAction { [weak self] _ in self?.play(trailer) }, for: .touchUpInside)
            row.addArrangedSubview(button)
        } else if let video = data.igdb?.videos.first, let url = video.watchURL {
            var config = UIButton.Configuration.gray()
            config.title = String(localized: "Trailer")
            config.image = UIImage(systemName: "film")
            config.imagePadding = 8
            config.cornerStyle = .large
            config.buttonSize = .large
            config.baseForegroundColor = Theme.primaryText
            let button = UIButton.sharingRow(config)
            button.addAction(UIAction { _ in UIApplication.shared.open(url) }, for: .touchUpInside)
            row.addArrangedSubview(button)
        }
        return row
    }

    private func statGrid() -> UIView? {
        var stats: [StatGrid.Stat] = []
        if let twitch = data.twitch {
            stats.append(.init(value: ShortNumber.text(twitch.viewers), caption: String(localized: "Watching on Twitch"), symbol: "eye.fill", color: .systemRed))
            stats.append(.init(value: ShortNumber.text(twitch.channels), caption: String(localized: "Live Channels"), symbol: "video.fill"))
            if twitch.followers > 0 {
                stats.append(.init(value: ShortNumber.text(twitch.followers), caption: String(localized: "Followers on Twitch"), symbol: "heart.fill"))
            }
        }
        if let players = data.steamPlayers, players > 0 {
            stats.append(.init(value: ShortNumber.text(players), caption: String(localized: "Playing on Steam Now"), symbol: "gamecontroller.fill", color: .systemBlue))
        }
        return stats.isEmpty ? nil : StatGrid.make(stats)
    }

    private func liveSection() -> UIView {
        let rail = RailView(Array(data.liveStreams.prefix(12)), size: { RailTile.size(width: 240, aspect: 16 / 9, subtitle: true) }) { [weak self] _, stream in
            self?.liveTile(stream) ?? UIView()
        }
        return DetailSection(
            title: String(localized: "Live Now"),
            content: [rail],
            action: (String(localized: "See All"), { [weak self] in self?.watchLive() })
        )
    }

    private func liveTile(_ stream: LiveStream) -> UIView {
        let tile = RailTile(
            .init(title: stream.userName, subtitle: stream.title, imageURL: stream.thumbnailURL(width: 480, height: 270),
                  badge: ShortNumber.text(stream.viewerCount), symbol: "person.fill"),
            width: 240, aspect: 16 / 9, images: images
        )
        tile.onTap = { [weak self] in
            self?.navigationController?.pushViewController(ChannelViewController(channel: StreamRouting.channel(from: stream)), animated: true)
        }
        tile.addInteraction(UIContextMenuInteraction(delegate: self))
        tile.accessibilityIdentifier = stream.userLogin
        return tile
    }

    private func ratingsSection() -> UIView? {
        var rings: [UIView] = []
        if let igdb = data.igdb, let critic = igdb.criticScore {
            rings.append(ScoreRing(score: Int(critic.rounded()), caption: String(localized: "Critics"), detail: String(localized: "\(igdb.criticCount) reviews")))
        }
        if let meta = data.steam?.metacritic {
            rings.append(ScoreRing(score: meta, caption: "Metacritic", detail: nil))
        }
        if let reviews = data.reviews, let percent = reviews.percentPositive, reviews.total >= 10 {
            rings.append(ScoreRing(score: percent, caption: String(localized: "Steam Reviews"), detail: Self.verdictText(reviews.verdict) ?? ShortNumber.text(reviews.total)))
        }
        if let igdb = data.igdb, let players = igdb.playerScore, igdb.playerCount >= 5 {
            rings.append(ScoreRing(score: Int(players.rounded()), caption: String(localized: "Players"), detail: Counted.ratings(igdb.playerCount)))
        }
        guard !rings.isEmpty else { return nil }
        let row = UIStackView(arrangedSubviews: rings)
        row.distribution = .fillEqually
        row.alignment = .top
        row.spacing = 8
        let card = DetailStyle.card()
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
        ])
        return DetailSection(title: String(localized: "Ratings"), content: [card])
    }

    static func verdictText(_ verdict: SteamReviews.Verdict?) -> String? {
        switch verdict {
        case .overwhelminglyPositive: String(localized: "Overwhelmingly Positive")
        case .veryPositive: String(localized: "Very Positive")
        case .positive: String(localized: "Positive")
        case .mostlyPositive: String(localized: "Mostly Positive")
        case .mixed: String(localized: "Mixed")
        case .mostlyNegative: String(localized: "Mostly Negative")
        case .negative: String(localized: "Negative")
        case .veryNegative: String(localized: "Very Negative")
        case .overwhelminglyNegative: String(localized: "Overwhelmingly Negative")
        case nil: nil
        }
    }

    private func trailersSection() -> UIView? {
        if let trailers = data.steam?.trailers, !trailers.isEmpty {
            let images = images
            let rail = RailView(Array(trailers.prefix(8)), size: { RailTile.size(width: 260, aspect: 16 / 9) }) { [weak self] _, trailer in
                let tile = RailTile(.init(title: trailer.name, imageURL: trailer.thumbnailURL, symbol: "play.circle.fill"), width: 260, aspect: 16 / 9, images: images)
                tile.onTap = { self?.play(trailer) }
                return tile
            }
            return DetailSection(title: String(localized: "Trailers"), content: [rail])
        }
        guard let videos = data.igdb?.videos, !videos.isEmpty else { return nil }
        let images = images
        let rail = RailView(Array(videos.prefix(8)), size: { RailTile.size(width: 260, aspect: 16 / 9, subtitle: true) }) { _, video in
            let tile = RailTile(.init(title: video.name, subtitle: "YouTube", imageURL: video.thumbnailURL, symbol: "play.circle.fill"), width: 260, aspect: 16 / 9, images: images)
            tile.onTap = { if let url = video.watchURL { UIApplication.shared.open(url) } }
            return tile
        }
        return DetailSection(title: String(localized: "Trailers"), content: [rail])
    }

    private func aboutSection() -> UIView? {
        let text = [data.igdb?.summary, data.steam?.shortDescription, data.twitch?.description]
            .compactMap { $0 }.first { !$0.isEmpty }
        guard let text else { return nil }
        var content: [UIView] = [ExpandableText(text, lines: 5)]
        if let story = data.igdb?.storyline, !story.isEmpty, story != text {
            let storyTitle = DetailStyle.label(.headline, size: 16, weight: .semibold)
            storyTitle.text = String(localized: "Story")
            content.append(storyTitle)
            content.append(ExpandableText(story, lines: 4))
        }
        return DetailSection(title: String(localized: "About"), content: content)
    }

    private func screenshotsSection() -> UIView? {
        guard let igdb = data.igdb else { return nil }
        let ids = Array((igdb.screenshotImageIDs + igdb.artworkImageIDs).prefix(16))
        guard !ids.isEmpty else { return nil }
        let full = ids.compactMap { IGDBGameDetail.imageURL($0, size: "1080p") }
        let images = images
        let rail = RailView(ids, size: { RailTile.size(width: 240, aspect: 16 / 9, title: false) }) { [weak self] index, id in
            let tile = RailTile(.init(title: "", imageURL: IGDBGameDetail.imageURL(id, size: "screenshot_med")), width: 240, aspect: 16 / 9, images: images)
            tile.accessibilityLabel = String(localized: "Screenshot \(index + 1) of \(ids.count)")
            tile.onTap = { self?.present(ImageGalleryViewController(urls: full, start: index, images: images), animated: true) }
            return tile
        }
        return DetailSection(title: String(localized: "Screenshots"), content: [rail])
    }

    private func timeToBeatSection() -> UIView? {
        guard let ttb = data.igdb?.timeToBeat else { return nil }
        let longest = [ttb.hastily, ttb.normally, ttb.completely].compactMap { $0 }.max() ?? 1
        let rows: [(String, TimeInterval?, UIColor)] = [
            (String(localized: "Main Story"), ttb.hastily, .systemTeal),
            (String(localized: "Main + Extras"), ttb.normally, .systemIndigo),
            (String(localized: "Completionist"), ttb.completely, .systemPurple),
        ]
        var content: [UIView] = rows.compactMap { title, value, color in
            guard let value else { return nil }
            return BarRow(title: title, value: DetailStyle.hours(value), fraction: CGFloat(value / longest), color: color)
        }
        if ttb.submissions > 0 {
            let note = DetailStyle.label(.caption1, size: 12, weight: .regular, color: Theme.secondaryText, lines: 0)
            note.text = String(localized: "From \(ttb.submissions) players on IGDB")
            content.append(note)
        }
        let stack = UIStackView(arrangedSubviews: content)
        stack.axis = .vertical
        stack.spacing = 14
        return DetailSection(title: String(localized: "Time to Beat"), content: [stack])
    }

    private func factsSection() -> UIView? {
        var facts: [(String, String)] = []
        let igdb = data.igdb
        if let date = igdb?.firstRelease { facts.append((String(localized: "Released"), date.formatted(date: .long, time: .omitted))) }
        if let list = igdb?.developers, !list.isEmpty { facts.append((String(localized: "Developer"), list.formatted(.list(type: .and)))) }
        if let list = igdb?.publishers, !list.isEmpty { facts.append((String(localized: "Publisher"), list.formatted(.list(type: .and)))) }
        if let list = igdb?.platforms, !list.isEmpty { facts.append((String(localized: "Platforms"), list.joined(separator: ", "))) }
        if let list = igdb?.modes, !list.isEmpty { facts.append((String(localized: "Modes"), list.joined(separator: ", "))) }
        if let list = igdb?.perspectives, !list.isEmpty { facts.append((String(localized: "Perspective"), list.joined(separator: ", "))) }
        if let list = igdb?.franchises, !list.isEmpty { facts.append((String(localized: "Series"), list.joined(separator: ", "))) }
        if let list = igdb?.engines, !list.isEmpty { facts.append((String(localized: "Engine"), list.joined(separator: ", "))) }
        if let steam = data.steam {
            if steam.isFree {
                facts.append((String(localized: "Price on Steam"), String(localized: "Free to Play")))
            } else if let price = steam.price {
                let text = price.discountPercent > 0 ? "\(price.formatted) (−\(ShortNumber.percent(price.discountPercent)))" : price.formatted
                facts.append((String(localized: "Price on Steam"), text))
            }
            if steam.achievements > 0 { facts.append((String(localized: "Achievements"), "\(steam.achievements)")) }
            if steam.controllerSupport { facts.append((String(localized: "Controller"), String(localized: "Full support"))) }
        }
        if let reviews = data.reviews {
            if let owners = reviews.ownersRange, owners.high > 0 {
                facts.append((String(localized: "Owners on Steam"), "\(ShortNumber.text(owners.low))–\(ShortNumber.text(owners.high))"))
            }
            if reviews.averageMinutes > 60 {
                facts.append((String(localized: "Average Playtime"), DetailStyle.hours(TimeInterval(reviews.averageMinutes * 60))))
            }
        }
        guard !facts.isEmpty else { return nil }
        return DetailSection(title: String(localized: "Details"), content: [FactList(facts)])
    }

    private func clipsSection() -> UIView {
        let clips = data.clips
        let images = images
        let rail = RailView(Array(clips.prefix(12)), size: { RailTile.size(width: 220, aspect: 16 / 9, subtitle: true) }) { [weak self] index, clip in
            let tile = RailTile(
                .init(title: clip.title, subtitle: [clip.broadcasterName, ShortNumber.text(clip.viewCount)].dotted, imageURL: clip.thumbnailURL, symbol: "play.fill"),
                width: 220, aspect: 16 / 9, images: images
            )
            tile.onTap = { self?.present(ClipFeedViewController(clips: clips, startIndex: index, pager: nil), animated: true) }
            return tile
        }
        return DetailSection(title: String(localized: "Top Clips This Week"), content: [rail])
    }

    private func relatedSection(title: String, games: [IGDBGameDetail.RelatedGame]) -> UIView? {
        guard !games.isEmpty else { return nil }
        let images = images
        let rail = RailView(Array(games.prefix(12)), size: { RailTile.size(width: 110, aspect: 3 / 4) }) { [weak self] _, game in
            let tile = RailTile(.init(title: game.name, imageURL: game.coverImageID.flatMap { IGDBGameDetail.imageURL($0, size: "cover_big") }), width: 110, aspect: 3 / 4, images: images)
            tile.onTap = { self?.open(game) }
            return tile
        }
        return DetailSection(title: title, content: [rail])
    }

    private func linksSection() -> UIView? {
        var rows: [LinkList.Row] = []
        for site in data.igdb?.orderedWebsites.prefix(8) ?? [] {
            rows.append(.init(title: Self.title(of: site.kind), subtitle: site.url.host(), symbol: Self.symbol(of: site.kind)) { [weak self] in
                self?.openWebLink(site.url)
            })
        }
        if let url = data.article?.pageURL {
            rows.append(.init(title: "Grokipedia", subtitle: url.host(), symbol: "books.vertical") { [weak self] in self?.openWebLink(url) })
        } else if data.finished, let url = data.igdb?.wikipediaURL {
            rows.append(.init(title: "Wikipedia", subtitle: url.host(), symbol: "books.vertical") { [weak self] in self?.openWebLink(url) })
        }
        if let url = data.igdb?.pageURL {
            rows.append(.init(title: "IGDB", subtitle: url.host(), symbol: "list.bullet.rectangle") { [weak self] in self?.openWebLink(url) })
        }
        guard !rows.isEmpty else { return nil }
        return DetailSection(title: String(localized: "Links"), content: [LinkList(rows)])
    }

    private static func title(of kind: IGDBGameDetail.WebsiteKind) -> String {
        switch kind {
        case .official: String(localized: "Official Website")
        case .communityWiki: String(localized: "Community Wiki")
        case .steam: "Steam"
        case .playStation: "PlayStation Store"
        case .xbox: "Xbox Store"
        case .nintendo: "Nintendo eShop"
        case .epic: "Epic Games Store"
        case .gog: "GOG"
        case .appStoreIPhone, .appStoreIPad: "App Store"
        case .googlePlay: "Google Play"
        case .itch: "itch.io"
        case .gameJolt: "Game Jolt"
        case .meta: "Meta Quest"
        case .discord: "Discord"
        case .reddit: "Reddit"
        case .youTube: "YouTube"
        case .twitter: "X"
        case .bluesky: "Bluesky"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .wikipedia, .twitch, .other: String(localized: "Website")
        }
    }

    private static func symbol(of kind: IGDBGameDetail.WebsiteKind) -> String {
        switch kind {
        case .official: "globe"
        case .steam, .playStation, .xbox, .nintendo, .epic, .gog, .appStoreIPhone, .appStoreIPad, .googlePlay, .itch, .gameJolt, .meta: "bag"
        case .communityWiki: "book"
        case .discord, .reddit: "bubble.left.and.bubble.right"
        case .youTube: "play.rectangle"
        default: "link"
        }
    }

    private func watchLive() {
        Haptics.selection()
        if let stack = navigationController?.viewControllers, stack.count >= 2,
           let previous = stack[stack.count - 2] as? TopViewController, previous.gameID == category.id {
            navigationController?.popViewController(animated: true)
            return
        }
        navigationController?.pushViewController(TopViewController(mode: .game(category), api: AppContainer.shared.api), animated: true)
    }

    private func play(_ trailer: SteamGameDetail.Trailer) {
        Haptics.selection()
        present(TrailerPlayerViewController(url: trailer.streamURL), animated: true)
    }

    private func open(_ game: IGDBGameDetail.RelatedGame) {
        Task { [weak self] in
            guard let self else { return }
            if let category = await self.loader.category(igdbID: game.igdbID) {
                self.navigationController?.pushViewController(GameDetailViewController(category: category), animated: true)
            } else if let url = URL(string: "https://www.igdb.com/games/\(game.name.igdbSlug)") {
                self.openWebLink(url)
            }
        }
    }
}

extension GameDetailViewController: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let login = interaction.view?.accessibilityIdentifier,
              let stream = data.liveStreams.first(where: { $0.userLogin == login }) else { return nil }
        return ChannelActions.configuration(login: stream.userLogin, broadcasterID: stream.userID, name: stream.userName, from: self)
    }
}

/// A trailer in the system player, with the floating stream held quiet while it plays. Beside a stream on a TV it plays on
/// this device and without its sound.
@MainActor
final class TrailerPlayerViewController: AVPlayerViewController {
    init(url: URL) {
        super.init(nibName: nil, bundle: nil)
        let trailer = AVPlayer(url: url)
        let isBesideTV = PlaybackSession.shared.onTV != nil
        trailer.allowsExternalPlayback = !isBesideTV
        trailer.isMuted = isBesideTV
        player = trailer
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        PlaybackSession.shared.setSuppressed(true)
        player?.play()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil else { return }
        player?.pause()
        PlaybackSession.shared.setSuppressed(false)
    }
}

private extension Array where Element == String {
    /// Chip titles without repeats that differ only in case.
    func uniquedForChips() -> [String] {
        var seen = Set<String>()
        return filter { seen.insert($0.lowercased()).inserted }
    }
}

private extension String {
    /// IGDB's page name for a game, as its own links spell it.
    var igdbSlug: String {
        lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
    }
}
