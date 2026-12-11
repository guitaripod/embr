# Embr — Agent Instructions

Native UIKit Twitch client for iPhone, iPad and Apple TV (browse + watch + chat), with a Cloudflare Worker backend for OAuth, HLS resolution and the Founding Member badges. One App Store record, universal purchase.

See `CONTRACTS.md` for the authoritative architecture, type names, and module map. This file is the working guide.

## Stack

- **EmbrCore** (`Core/EmbrCore/Sources/EmbrCore`): platform-agnostic Swift 6 logic — models, IRC/EventSub parsing, emote merge, HLS handling, Helix request specs, OAuth DTOs. **Compiles and tests on Linux and macOS.** No UIKit/AVFoundation/Combine/Security imports.
- **Embr** (`App/`, `Features/`, `Resources/`, xcodegen): programmatic UIKit, MVVM with Combine `PassthroughSubject`, GRDB, Swift 6 strict concurrency, iOS 18+, iPhone and iPad. Darwin-only — build on a Mac.
- **EmbrTV** (`TV/`, tvOS 18+, same bundle id): Embr Studio, the streamer's screen for their own channel while live (decision D33, amending D32). It plays no video: chat at couch size, the ad clock, the alert feed, moments over chat, moderation from the remote, the offline recap and the sample stream, all from Helix and EventSub. It compiles `Shared/Studio`, the chat engine and the services it needs straight from `App/`, `Features/` and `Shared/` (the list is in `project.yml`); platform differences are `#if os(tvOS)` in those files. Sign-in is Twitch's device code flow with the Studio scopes.
- **Shared/** (both apps): Embr Studio (`Shared/Studio`: `StudioSession`, `StudioSample`, `StudioSettings`, `StudioChimes`, `StudioProStore` with the Pro week, and the views both apps lay out), Founding Member (`SupporterStore`, `SupporterDirectory`, `SupporterAccent`, `SupporterLook` with the themes, chat fonts and icons, `SupporterChatPreview`, `SupporterTag`, `SupporterHeroStage` (the flame of the chosen colour hung on MidgarKit's shared Metal hero, `MidgarHeroView`, which pulses when a colour is picked and celebrates the purchase on both apps), and `SupporterCopy` with every word people read about it) and `FavoritesSync`. Studio's platform-agnostic logic (event decoding, the ad clock, the alert queue, the session tally, its Helix requests) lives in `EmbrCore/Studio`.
- **services/embr** (Worker `embr`; `services/embr-demo-mail` is the App Review mail helper): Cloudflare Workers (Hono, KV). OAuth code exchange/refresh, app-token minting, HLS playlist resolution + proxy. TypeScript, vitest.
- **MidgarKit** (from the monorepo's `packages/MidgarKit` by path, `project.yml`, decision D15): `MidgarCore` (logging, HTTP, Midgar ID), `MidgarCommerce` (the purchases), `MidgarUI` (version info, the iPhone's sidebar), `MidgarPortal` (the More Apps card). `EmbrMidgar` (`App/EmbrMidgar.swift`) is the composition root for all of it.

## The Midgar platform (invariants)

- **Worker behind the gateway.** Every API request to Embr's worker goes to `https://api.midgarcorp.cc/v1/embr/...` through `MidgarGatewayTransport` (MidgarCore.HTTP, `X-App-ID: embr`). The client for it carries no Midgar ID and no `Authorization`: the worker reads no credential. The gateway sends `X-Forwarded-Prefix: /v1/embr`, and the worker builds its HLS proxy links from it. `/hls/proxy`, `/embed` and `/auth/callback` are public gateway calls (AVPlayer, the web view and Twitch cannot send `X-App-ID`).
- **Twitch redirect URI** stays `https://embr.guitaripod.workers.dev/auth/callback` (`Configuration.twitchRedirectURI`), the one registered in the Twitch console. It is a browser navigation inside `ASWebAuthenticationSession`, not an app network call, so it needs neither the gateway nor an ATS exception. It is the only place that host appears in the app; changing it needs a console change first.
- **Every purchase gives the buyer something** (D37). Nothing in Embr asks for support, thanks anyone for it or sells a thing that unlocks nothing: the tip jar is gone from both apps (its three products still exist in App Store Connect, `store/products.json` and the registry, unsold and unreferenced by the app; taking them off sale is the founder's call), the page that held it is Help & Feedback, and the looks purchase is sold as what it is.
- **Purchases** go through one `MidgarStore` (`EmbrMidgar.commerce`) in `Mode.purchases`: the Founding Member non-consumable (`SupporterStore`, entitlement `supporter`) and Studio Pro. People read "Founding Member" everywhere (`SupporterCopy`); the product id, the entitlement, the worker routes and KV keys, the types and the `supporter` log category keep the old name, because they are stored or shared and nobody reads them. Founding Member unlocks only looks: themes (`SupporterTheme`, carried down every window by the `SupporterThemeTrait` trait that `Theme.background`/`surface`/`surfaceElevated` resolve against), accent colors (`SupporterAccent` behind `Theme.accent`), chat fonts (`SupporterChatFont`, read by `MessageLayout` through `SupporterLook.unlocked`), eleven iPhone icons, and for everyone in Embr to see a flame badge in the supporter's color, their name in that color or glowing, and a founding number. The purchase screens are a fitting room: every look can be tried on (a trait override on the screen plus `SupporterChatPreview`, drawn by the real `MessageLayout`), and the purchase keeps what was tried on. Nothing about watching or chat may ever sit behind it (Twitch's developer agreement forbids charging for watching).
- **Supporter badge.** `SupporterStore` posts the signed transaction and the Twitch token once to `POST /supporters/claim`; the worker verifies the JWS to Apple Root CA G3 and the token with Twitch (client id must be Embr's), then stores `supporter:<twitchUserID>` with the founding number (one past the highest, kept when the badge moves) and the badge color and name style as KV metadata. `POST /supporters/style` changes the color and style, proven with the token again. Every app reads `GET /supporters` (`SupporterDirectory`: ids, numbers, colors, styles) and `MessageLayout` draws the badge in the supporter's color and their name in it or glowing, unless the viewer turns off Founding Member Name Colors. The token travels in the body, is read once and never stored; this is the one worker route that reads a credential.
- **Favorites sync** through iCloud key-value storage (`FavoritesSync`, `FavoritesLedger` in EmbrCore: later add or removal wins per channel). The Apple TV keeps its database in Caches (tvOS keeps nothing else), so the ledger restores the favorites if the system purges it.
- **Apple TV sign-in** is Twitch's device code flow (`DeviceAuthorization`, `TVSignInViewController`, `AuthService.completeDeviceLogin`), straight from the TV to `id.twitch.tv` with the client id and no secret; refresh goes through the worker like every session. The TV app runs as the current tvOS user (`com.apple.developer.user-management`), so each person has their own sign-in and favorites.
- **Midgar ID** starts at launch (`EmbrMidgar.start()`), in the team keychain group `cc.midgarcorp.shared`. The app's own group stays first in the entitlements so the Twitch tokens already in the Keychain keep resolving. A test host and a DEBUG demo capture start nothing and reach no Midgar service.
- **Privacy** is declared in `Resources/PrivacyInfo.xcprivacy`, `store/privacy-label.md` and `web/midgarcorp/src/content/legal/embr/`: Midgar ID and a supporter's Twitch user id (User ID, linked), Founding Member and Studio Pro (Purchase History, linked), reports (Other User Content, not linked), More Apps (Product Interaction, not linked). Change one and change all three plus `LegalText.privacy` (one localized string per section).
- **Review prompt**: `ReviewPrompt` asks through MidgarKit's shared `MidgarReviewPrompter` (`docs/review-moments.md` in the monorepo) as a channel visit ends, over the page the viewer comes back to: 3 minutes on a stream confirmed live is a good moment, 20 minutes the peak, and a favorited channel adds momentum. When `WatchOffer` makes its offer on leaving, the offer speaks for that ending and no moment is reported; a session that asked shows no offer (`onAsk`). Playback that stops after its recoveries and a failed schedule load go through `MidgarLog.failure`.
- **Founding Member offer.** `WatchOffer` (`Features/Supporter`) offers the fitting room through `MidgarOfferPolicy`: after the second live stream watched for the review prompt's three minutes (one per visit to a channel), then after every sixth more and three days apart, three times in all, never to a member and never in a session that asked for a rating. It opens as a sheet once the viewer has left the stream, never over video, and waits when a back swipe is abandoned, another stream or a sheet is in front, or the window left the foreground. The fitting room sends `paywall.view` once per page for someone who can still buy, with where it was opened from: `settings` (its row, and always on Apple TV), `feature` (Hyper Low Latency's switch and sheet) or `moment` (the offer). A live stream's quality picker ends with a Hyper Low Latency row that opens its sheet, which is the only place the player tells a viewer without Founding Member that it exists. A capture poses the offer with `-screenshotWatchOffer 1 -screenshotPopAfter <seconds>` on a `channel` route; a posed offer is not counted against the three. The offer is presented one main-queue turn after the way back has finished and the fitting room's look controls are built one section per frame (`SupporterLookControls`), because building everything at once held an iPhone XS's main thread for about 190 ms before the sheet could move. What is left is one long frame as the sheet comes up, 75 to 130 ms on an iPhone XS and 76 to 94 ms on an iPad Pro M1 (2026-11-20; `fitting room built in N ms` in the log is the page's own 9 to 20 ms of it), most of it UIKit laying the page out inside the presentation, as for the app's other sheets.
- **Sidebars.** `App/EmbrSidebarOutline.swift` is the one list the iPad's tab sidebar (`RootTabBarController`) and the iPhone's `EmbrPhoneSidebar` (MidgarKit's `MidgarSidebar`, installed wherever the window does not show the system's sidebar) both read: the rooms (Clips, Following, Favorites, Top, Chats, Search, Settings), Live Now, then Now Playing, Chats, Favorites and Recently Watched, with the same titles, symbols, header and footer, so a row is added there; `SidebarOutlineTests` fails when the iPhone drops or reorders a row the iPad lists. The iPhone adds Embr Studio after them, open, since Studio Pro gates only what is inside it (the iPad reaches it through Settings); Clips is a room of its own, first in the bar for a signed-in viewer. The iPhone leads with the first live channel (Watch) and offers Founding Member last, only to someone without it, opening the fitting room with `placement: .sidebar`; nothing is locked. It keeps what it lists and reads the models again only after they have held still for 0.8 s with no finger on the screen in front, so `sidebarContent` and a landing read nothing. A Debug launch with `MIDGAR_SIDEBAR=open|peek|end|drag|<item id>` (devicectl `--environment-variables`) acts two seconds after the first screen: `open` and `end` log `Sidebar reads:` (what VoiceOver says), `drag` logs `Sidebar drag:` frame counts. With `SHOT_ROUTE=top`, `SHOT_THEME=light|dark|system` picks the look (it is the saved setting, so put it back after) and `SHOT_TURNAT=<seconds>` turns Top sideways for a landscape look.
- **Clips gate.** `Features/Clips/ClipModeTransition` covers the room switch in a `MidgarStageView` (the shared 120 Hz Metal stage): on enter the room cuts to black and a seam opens into the live feed; on exit the live feed closes to that seam. `ClipGateShader.metal` is compiled into the app and `ClipGateRenderer.prepare()` builds its one pipeline at launch, off the main thread. In a phone-shaped window the gate requests landscape and waits for the turn behind the seam; leaving keeps the window landscape, which every room supports, so the exit is one 120 Hz close rather than a second rotation. `SHOT_ROUTE=clipsgate` with `SHOT_ENTERAT`, `SHOT_EXITAT` and `SHOT_CYCLES` drives it in Debug.

## Code style (non-negotiable)

- `final class` for classes; `nonisolated struct: Sendable` for value types.
- `@available(*, unavailable) required init?(coder: NSCoder) { fatalError() }` on every custom view/VC.
- Programmatic only — no storyboards/XIB. `UIStackView` first, then anchors. Two places lay out by frame: chat cells (perf) and `FullscreenChatStageView`, which divides one rectangle between the picture and chat on every layout.
- ViewModels expose `PassthroughSubject<T, Never>` (never `@Published`); chat hot path emits batches, not per-message. VCs are `@MainActor`, bind in `viewDidLoad`, hold `Set<AnyCancellable>`.
- Service protocols in EmbrCore where platform-agnostic; concrete singletons (`.shared`) injected through inits with defaults.
- GRDB: `nonisolated struct` records, `DatabaseMigrator.registerMigration("vN")`, never edited after release.
- `UIBackgroundConfiguration.listCell()` on list cells. Symbol effects on live/active states.
- No comments, no MARK, no file headers. `///` doc comments sparingly. SPM only.
- Swift Testing (`@Test`, `#expect`) — never XCTest.

## Build & test

### EmbrCore (works anywhere, including Linux CI)

```bash
scripts/core-test.sh          # swift build + swift test
swift test --filter IRCParser # one suite
```

### iOS app — MANDATORY: use the scripts (Mac only)

xcodegen regenerates `Embr.xcodeproj` from `project.yml` on every build, so:

```bash
scripts/setup.sh         # one-time: .env.local + Secrets.swift + xcodegen + spm
scripts/ios-build.sh     # device build, with staleness assertion
scripts/ios-deploy.sh    # build + install + relaunch on EMBR_DEVICE_UDID
```

`ios-build.sh` runs `xcodegen generate` first, captures the real xcodebuild exit code via `pipefail`, surfaces Swift 6 concurrency errors, and asserts no `.swift` is newer than the built binary (catches no-op rebuilds). Adding/removing any file → just run `ios-build.sh` (it regenerates the project). Never call `xcodebuild` raw.

App tests (Swift Testing, `Tests/EmbrTests`, the gateway transport, the settings pages, the review migration):

```bash
export EMBR_BUNDLE_ID=com.guitaripod.embr EMBR_TEAM_ID=P4DQK6SRKR
xcodegen generate
xcodebuild test -project Embr.xcodeproj -scheme Embr -destination 'platform=iOS Simulator,id=<udid>' CODE_SIGNING_ALLOWED=NO
```

### Apple TV app (Mac only)

```bash
scripts/tv-build.sh                 # simulator build (default) or: scripts/tv-build.sh device
xcodebuild test -project Embr.xcodeproj -scheme EmbrTV -destination 'platform=tvOS Simulator,id=<udid>' CODE_SIGNING_ALLOWED=NO
```

`EmbrTVUITests` drives the Siri Remote (`XCUIRemote`) through the welcome screen, the sample stream's ad clock, status line, moments and message actions, Settings and the Studio Pro paywall, and attaches a screenshot of each screen. App Store and review captures launch with `-tvRoute sample|welcome|pro|settings|supporter|supporterowned` (`-tvSettingsSection <index>` shows one settings section) and, on the sample, `-tvMoment raid|gift|hype|poll|prediction|adsoon|adrun|offline|actions` (DEBUG only, `TV/App/TVScreenshotRoute.swift`). Device builds sign Debug with the `Embr tvOS Development` profile (`~/.config/midgar/signing/`).

Brand art (TV layered icon, the static Top Shelf images, the supporter badge and large flame in every color, supporters' iPhone icons including Midnight, Paper, Neon and Pixel) is rendered by `swift scripts/render-brand-art.swift <dir>`. The iPhone supporter screen poses for screenshots with `-screenshotRoute supporter -screenshotLook theme,flame,nameStyle,font,accent -screenshotScroll <points>`; demo chat (`-embrDemo`) has three supporters.

### Worker

```bash
cd workers
npm install
npm run typecheck      # tsc --noEmit
npm test               # vitest
CLOUDFLARE_API_TOKEN=$(cat ~/.cloudflare-api-token) npx wrangler dev     # local
CLOUDFLARE_API_TOKEN=$(cat ~/.cloudflare-api-token) npx wrangler deploy  # prod
```

Worker secrets: `wrangler secret put TWITCH_CLIENT_ID` / `TWITCH_CLIENT_SECRET` (prod) and `services/embr/.dev.vars` (local). KV namespace `TOKENS`.

## Logging — agents read this

`MidgarLog` (MidgarCore) mirrors os_log AND `Library/Logs/embr.log` (rotates at 2 MB, three archives kept). Categories: `app, auth, api, eventsub, chat, emote, playback, persistence, supporter, studio` (Embr's, in `LogCategories.swift`) plus MidgarCore's `account, commerce, network, portal, ui`. To pull from a device, use the `ios-device-logs` skill / `devicectl ... copy from --source Library/Logs/embr.log`.

## Secrets / config

`.env.local` (gitignored, made by `setup.sh`): `EMBR_BUNDLE_ID`, `EMBR_TEAM_ID`, `EMBR_DEVICE_UDID`, `EMBR_DEVICE_NAME`. `App/Secrets.swift` (gitignored, copied from `Secrets.example.swift`): `twitchClientID`, `redirectURI`. The worker address is not a secret: it is `Configuration.workerBaseURL`, the gateway route. Never commit either.

## Reality

- The video path resolves the stream's HLS playlist Worker-side and plays it with `AVPlayer`; it can break if Twitch changes upstream playback behavior. The player sits behind `VideoPlaying`, with `WebViewPlayer` (official embed) as the fallback.
- Chat is EventSub-first (`channel.chat.message`); IRC `justinfan` is a logged-out-preview-only leg.
- Live playlists are read on the device (`HLSVideoPlayer.readsTwitchDirectly`, set for live sources): the worker resolves the stream once and the player reads Twitch's own master (the `src` of the proxy link, `PlaybackResolution.upstreamMasterURL`) through `TwitchPlaylistLoader`, an `embr-hls://` resource loader that sends every variant's reloads back through itself and rewrites each with `LivePlaylistRewriter` (EmbrCore) before AVPlayer sees it. A standard viewer used to cost the worker a playlist reload every 2 s (about 1,800 requests an hour, about 90,000 of the account's 100,000 free requests a day on 2026-12-11); now it costs one resolve per stream and each token refresh. The standard rewrite is byte-identical to the worker's `prepareLivePlaylist` + `stripAds` + `restateTargetDuration` (checked on 10,000 generated Twitch-shaped playlists), so the two must change together. The worker's `/hls/proxy` still serves VODs, older app versions, a TV route (a custom-scheme playlist cannot be handed to AirPlay or a wired display; `followRoute()` moves a playing stream between the two when the route changes), a master the device cannot read, and a page whose direct playlists failed twice in a row before playing.
- A channel page's poll and prediction are read from Twitch's GQL on the device too (`ChannelEventsGQL` in EmbrCore, both persisted queries in one batched POST, every 15 s idle and 5 s while one runs); its reading matches the worker's `fetchChannelEvents` exactly (checked on 3,000 generated batches), so the two change together. `ChannelEventsPoller` asks the worker's `/events/:login` only when Twitch cannot be reached.
- Live latency (`LiveLatency`, worker `src/latency.ts`): the standard rewrite states Twitch's real 2 s target duration (Twitch says 5, and AVPlayer stays 3 target durations from the end), so live plays about 10 s behind. The experimental Hyper Low Latency setting is a Founding Member perk the worker enforces: only `POST /playback/:login` with the supporter purchase's signed StoreKit transaction (`SupporterStore.purchaseProof()`) returns the session's `hyperUrl`, Hyper links are signed over their mode so `latency=hyper` cannot be added by hand, and KV `config:hyperLatency` = `off` switches it off for everyone. Hyper pins one variant (`HLSVideoPlayer.pinsVariant`, because adaptive switching reads the growing segments as a slow network) and plays it through the same loader with `LivePlaylistRewriter(latency: .hyper)`: prefetch segments listed as segments, the first URI kept per sequence number (AVPlayer stops when one changes), ads stripped, the real target duration. Going back to live restarts the variant, which lands about 3 s behind, where a seek lands 4.5–6; while the audio goes to a TV it plays standard. The worker's `/hls/segment` Hyper links stay for 1.5.3. The ad stripper (`LiveAdStripper`) keeps only the newest unbroken content run with Twitch's sequence numbers and its `EXT-X-MAP`. `embr.log` prints `HLS load … playlists=on device|as linked` per load and `HLS latency <s> standard|hyper` about twice a minute.
- **Checking a screen on a real phone without hands**: every `-screenshot…` option can also be given as an environment variable (`SHOT_ROUTE=channel`, `EMBR_DEMO=1`), which is how `xcrun devicectl device process launch --terminate-existing -e '{…}' com.guitaripod.embr` passes them. `-screenshotFrameWatch 1` starts MidgarKit's `MidgarFrameWatch`: every frame the main thread kept the display waiting 50 ms or more for is a log line (`Frame wait N ms`), and each stretch ends with its count (`Frame watch, until leaving the page: 412 frames, worst wait 76 ms, 3 late, 1 of 50 ms or more`), so a run ends with numbers for whether a screen stuttered. Full screen on a phone is driven by `channelfull` with `-screenshotStepLayouts glass,page,band,ticker,focus -screenshotStepAt <s>` (one layout every 0.7 s) and `-screenshotLeaveFullscreenAt <s>` (the real button, then upright); a headless simulator cannot turn, so `-screenshotTurnBack <s> -screenshotFakeTurn 1` swaps the window's sides instead. `-screenshotKeyboard emotesraised` opens the emote keyboard and pulls it up to the picture. `-screenshotSnapshotAt <seconds>` (any route, `-screenshotSnapshotName` names it) draws the window into `Library/Logs/<name>.png`; `devicectl device capture screenshot` takes the true screen. Pull `Library/Logs` with `devicectl device copy from --domain-type appDataContainer`. **A demo launch starts from nothing: it removes the app's whole defaults domain (`DemoWorld.resetLaunchState`), and the `supporter` routes pose the supporter store, so run those only on a phone that has no real install of Embr.** On a phone in real use the route `offer` presents the offer sheet as it stands for that person, poses nothing and writes nothing: `SHOT_ROUTE=offer SHOT_FRAMEWATCH=1 SHOT_SNAPSHOTAT=7` (the sheet comes up three seconds after launch).
