# Embr App Privacy label

Answers for App Store Connect, App Privacy section. Apple does not expose this section through the API; `store/app-privacy.json` holds the same rows and is applied with `asc web privacy plan`, `apply` and `publish` (ops/runbooks/submissions-and-review.md). It matches `Resources/PrivacyInfo.xcprivacy` and the policy at https://midgarcorp.cc/legal/embr/privacy (source: `web/midgarcorp/src/content/legal/embr/privacy.html`, last updated 22 December 2026). The Privacy Policy URL on the app info (`store/metadata/ios/app-info/*.json`) moves from the worker page to that address with this release; `midgar listing` pushes it and, under the `metadata_edit` policy, only with the founder at a terminal.

This replaces the earlier label, "Data Not Linked to You: User Content only", which no longer holds once the app keeps a Midgar ID and purchases are reported to the Midgar ledger.

## Top-level answers

- Do you or your third-party partners collect data from this app: Yes.
- Data used to track you: none. No data type is used for tracking. The app asks for no tracking permission and `NSPrivacyTracking` is false with no tracking domains.
- Privacy policy URL: https://midgarcorp.cc/legal/embr/privacy

## Data types collected

| Data type (Apple) | Linked to the user | Used to track | Purpose | What it is in Embr |
| --- | --- | --- | --- | --- |
| Identifiers, User ID | Yes | No | App Functionality | The random Midgar ID: sent as the sign-in token to `api.midgarcorp.cc` for the purchase ledger and for "Your Midgar" in the More Apps screen; carried by purchases as Apple's app account token. It is never sent with playback, report, sign-in or config requests to Embr's own worker. For a Founding Member (product id `supporter`, called Founding Supporter up to 1.5.1) signed in with Twitch, the Twitch user id too: Embr's worker stores it with the purchase's original transaction id, the founding number and the badge color and name style the member picks, and publishes all but the transaction id in `GET /supporters` so every Embr viewer can draw the chat badge and name; the Twitch token that proves the account is read once and not kept. |
| Identifiers, Device ID | Yes | No | App Functionality | The app reads no advertising identifier and no vendor identifier. MidgarKit's App Attest key id, per app and per device, stored with the Midgar ID when the ID is created or joined. App Store and TestFlight builds use App Attest's production environment whether or not the app has the App Attest entitlement (Apple, App Attest Environment entitlement), so released builds create it. |
| Purchases, Purchase History | Yes | No | App Functionality | The App Store transactions of Founding Member (non-consumable, unlocks only looks) and of Studio Pro (monthly and yearly auto-renewing subscriptions and a lifetime non-consumable, entitlement `studio`), renewals included, sent to the Midgar ledger with the Midgar ID. Versions up to 1.5.1 also sold three tips (consumables that unlocked nothing), reported the same way; the app no longer offers them, so the row is unchanged. For a member signed in with Twitch, Embr's worker also keeps the purchase's original transaction id with the Twitch user id (User ID row). RevenueCat has no SDK in the app (registry `rc_mode` is notifications-only). |
| Usage Data, Product Interaction | No | No | Analytics | The anonymous More Apps events (opened, shown, tapped) sent by MidgarKit with no identifier. Through the same anonymous client the app also counts which of its features are used in a week, whether the install is free, on a trial, paying or lapsed, how soon after installing its main use was first reached and which version of a screen under test was shown, and, held back for six to forty-eight hours and counted one fact at a time, what led up to a purchase or to a renewal being turned off. Each is a word from a fixed list; none carries an identifier. |
| User Content, Other User Content | No | No | App Functionality | The chat message, its author, the channel and the reason of a chat report the person submits (App Store Guideline 1.2), and the same for a block. Sent to Embr's worker without the Midgar ID or any Twitch token. This is unchanged from the earlier label. |
| Diagnostics, Crash Data | No | No | App Functionality | When the app crashes or freezes, MidgarKit sends one crash card to `api.midgarcorp.cc/v1/signals/diagnostics`: the kind of fault, the code addresses on the stack, the app build, the OS version and the device model, at most five a day. It holds no memory, no message text, no file path, no Midgar ID and no device identifier, and the request carries no `Authorization` header. A TestFlight or development build sends none, and turning Usage Counts off in the app's settings stops it. |
| Diagnostics, Performance Data | No | No | App Functionality | Daily numbers from MetricKit, sent as anonymous counts through the same signals client: how long the app takes to start, how long it stopped responding, the memory it used and how often the system ended it. Usage Counts turns them off too. |
| User Content, Customer Support | Yes | No | App Functionality | New with the bug board (MidgarKit 4.28.0, decision D70): what a person writes in Report a Bug, the answers they get, and whether they pressed Me Too on a known problem, sent to `api.midgarcorp.cc/v1/board` with the Midgar ID and only when the person sends it. Kept until the person deletes it, or a year after the last thing that happened in it. A copy goes to a private GitHub repository under an id of its own, without the Midgar ID, and to Anthropic's Claude only after the person said yes to that on the board. Publish it before the first version that has the board goes on sale. |
| User Content, Photos or Videos | Yes | No | App Functionality | New with the bug board: the pictures a person attaches to a report, up to four at a time, without their metadata, sent and kept like the report above and deleted after 180 days at the latest. The screenshot a person is asked about stays in memory unless they send it. |
| Diagnostics, Other Diagnostic Data | Yes | No | App Functionality | New with the bug board: the facts that go along with a report, shown to the person before they send it: the app's version and build, how it was installed, the system version, the device model, the language, the text size, the accessibility features in use, the kind of connection, Low Power Mode, what was bought in the app, how the person came to the page and, when they came from a crash's message, that crash's fingerprint. |

Everything else is "Data Not Collected".

## iCloud and Apple TV

- Favorite channels sync through the person's own iCloud key-value storage (`com.apple.developer.ubiquity-kvstore-identifier`). Apple stores them for the person; the developer receives nothing, so it adds no data type.
- The Apple TV app (universal purchase, same record) is Embr Studio from 1.5.0 and collects the same data types and no others. It runs as the current tvOS user (`com.apple.developer.user-management`), so each person's sign-in and settings stay in their profile. Its sign-in uses Twitch's device code flow straight from the TV to Twitch.
- Embr Studio (Apple TV, iPhone, iPad) reads the streamer's own channel, or one they moderate, straight from Twitch: EventSub over `eventsub.wss.twitch.tv` and Helix on `api.twitch.tv` with the person's token. Nothing of it reaches Midgar's servers, so it adds no data type. Its quick messages sync through the person's own iCloud key-value storage; the recap (kept a day), the viewer history and the Pro week's start (Keychain, not synchronizable) stay on the device.

## Twitch and the other services the app talks to

- Sign in with Twitch is optional. The authorization code and refresh token pass through Embr's worker (a Cloudflare Worker behind `api.midgarcorp.cc`), which exchanges them with Twitch and keeps no copy; the access token lives only in the device Keychain. Apple's label covers what the developer collects, and nothing here is stored by us, so it adds no data type.
- Video, chat, follows and channel data come straight from Twitch (`api.twitch.tv`, `irc-ws.chat.twitch.tv`, `eventsub.wss.twitch.tv`, `usher.ttvnw.net`, `player.twitch.tv`). The emote sets come from 7TV, BetterTTV and FrankerFaceZ and recent chat from `recent-messages.robotty.de`. Chatter Details (on by default, Settings › Chat) asks IVR's public `api.ivr.fi` for a channel's chatter count and a chatter's follow and subscription age, and `logs.ivr.fi` for that chatter's earlier messages in the channel, when the person opens the In Chat list or a chatter's card; the answers are kept in memory for ten minutes and never written to disk. These are third-party services the person reaches through the app; they receive the channel name or id and the IP address. Embr sends none of them the Midgar ID.
- Subtitles, What Was Said and the marks on messages read aloud (2.0) read the stream's sound from Twitch and write it down with Apple's on-device speech and translation models: while subtitles are on, while the list is open and, unless Mark Messages Read Aloud is off in Settings › Subtitles, for about a minute after the person writes in chat, once the language's model is on the device (the app asks before it downloads one). Sound and words live in memory, are never written to disk or sent anywhere and go when the person leaves the stream; the microphone is never used. Nothing is collected, so it adds no data type.
- Shared pages (`services/embr-link`, embr.midgarcorp.cc) add no data type: the app builds a link on the device and sends nothing, a chat message a person adds lives in the link itself, and the site keeps neither the words nor a log of the addresses asked for. Save Image asks for add-only access to the photo library (`NSPhotoLibraryAddUsageDescription`), which reads nothing.
- The worker sees an IP address like any server and stores none. Cloudflare may keep standard request logs for a limited time; IP address is not a data type in the label.

## Data types answered "not collected", and why

- Contact Info, Contacts, Browsing History, Search History, Sensitive Info, Financial Info, Health & Fitness, Location: none.
- Other Diagnostic Data beyond what goes along with a report (row above): none. Only that, the crash cards and the daily performance numbers in the table leave the device; MetricKit's full reports never do. The session log stays on the device and is shared only when the person exports it.
- User Content: nothing beyond the chat reports and the bug board's rows above.

## Third-party SDK notes

- MidgarKit: `MidgarPortal` ships a manifest that declares Product Interaction for Analytics, not linked, matching the row above.
- SDWebImage and GRDB: no data collected.

## Required-reason APIs (in the manifest, not in the label)

- UserDefaults `CA92.1` (own settings and caches), File timestamp `C617.1`.
