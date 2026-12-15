# The Clips feed

A dedicated room for short clips, drawn only from channels the viewer follows, with a tape that
never repeats and always has a visible end.

This document is the design. It is written to be argued with.

**Built so far.** `ClipsViewController` and `ClipsFeedModel` in `Features/Clips`, `ClipTape` in
`EmbrCore`, the seen store and sweep bookkeeping as migration v2 of the app's GRDB database, and the
tab wiring. That is slices 1–3 below plus the end card of slice 4. Every page names its channel as a
link, with the live badge when that channel is on air, and the gate closes onto the channel page in
the room the viewer came from; the end card leads with a followed channel that is live now (the one
just watched when it is). The player's settings sheet changes playback speed in quarter steps, what
happens at the end of a clip, the double-tap skip distance, the hold-for-speed rate, when the controls
hide, and sound; the same options apply from a channel's clip sheet. In any sideways or tablet window
the room keeps its controls in two bottom corner clusters under the thumbs, hides the iPad sidebar
while the tape plays, and centres its card in the safe area clear of a Duo's vertical bar. Not built
yet: the sheet that lists what is new by channel behind the header, resume markers inside that sheet,
and the `games` shelf, which needs its own cached `game_id` queries.

---

## 1. The one decision everything else follows

**This is not TwitchTok. It is the shelf of things my follows did while I was away.**

Every platform that owns a short-video feed treats "Following" as the stable substrate and the
algorithmic feed as the mutable experiment. TikTok's Refresh in 2023 resets For You and explicitly
leaves Following, the profile and the inbox untouched. Instagram's recommendation reset in 2024 does
the same and warns it will make the app worse for a while. YouTube deleted the Subscriptions tab in
November 2026 and the reaction was the loudest UI backlash of the year — "It's the only tab I use",
386 points.

Twitch itself landed on the hybrid: Stream Recaps sit *above* the algorithmic feed and are built for
followers. Its CPO says plainly, "We're not trying to be TwitchTok."

So the first screen a signed-in viewer gets is **their follows**, and the algorithmic shelf is the
one behind it. That is the opposite of TikTok's information architecture, and it is the only version
of this feature that Embr can win, because the follow graph already exists and nobody else has it.

The second decision, and the one users will feel most: **16:9 is the format.** Twitch's CPO calls
horizontal video "one of the biggest impediments" to its own feed. The top complaint about Twitch's
new clips page is that it shows horizontal games as vertical thumbnails, strips the clip length,
views and clipper, and hijacks scrolling into the next clip. Every one of those is a TikTok pattern
applied to footage that is not TikTok. Embr's feed is horizontal-first: the clip is the hero, the
letterbox carries information instead of blur, and portrait stacks it in a page-height stage rather
than pretending it fills a phone.

---

## 2. What the evidence says the feed must do

Five findings, each with a source, each changing a design decision.

| Finding | Evidence | What it decides |
|---|---|---|
| Repetition, not session length, causes fatigue | 2025 survey (n=152): repeat exposure F=63.4, p<.001; session duration p=.23. 2026 study (n=425): recommendation novelty has the largest association with information fatigue | Novelty is the metric. A seen-store beats a better ranker |
| People want "new since I last looked", not "oldest first" | Zero requests for oldest-first across 575 harvested Reddit items; the recurring quotes are "posts from 3 days ago", "videos from February", "I just want to see my subscriptions again" | The default sort is *delta*, not time. "Catch up" exists but is worded and scoped as unseen, dated |
| People tolerate repeats they can see coming | The angriest repeat review is about YouTube *removing* the red watched bar | Seen-state must be visible, not silent |
| A "Following" tab is used as a repair tool | "if your fyp starts getting derailed... just switch to the Following tab for a while" | Following is the default here, so it must never be the thing that decays |
| Audio is the content | "85% watch without sound" is a 2016 Facebook number measuring muted autoplay. Twitch users file one-star reviews for audio that drops out and needs a restart | Sound on by default, permanent mute control with memory, captions whenever muted |

Sources are collected in `docs/clips-feed-research.md`; the short list is Twitch's Stream Recaps
blog (Oct 2026), TechCrunch on TikTok Refresh (2023) and Instagram's reset (2024), 9to5Google on
YouTube's redesign (Nov 2026), and the two 2025/2026 fatigue studies.

### The fatigue finding, applied literally

If novelty is the lever, then the feed should be able to answer, at any moment: **how much of this
have I not seen, and how much is left?** That is a product requirement, not a metric:

- The tape is composed from *unseen* clips only.
- The top of the feed says how many are new since the last visit.
- The end of the tape is a real card, not another clip, and it points at the live channel.

---

## 3. The room

### 3.1 Where it lives

A dedicated tab, first in the bar for a signed-in viewer:

```
Clips · Following · Favorites · Top · Chats        (Settings and Search in the sidebar)
```

The phone bar has five slots and there are now seven rooms. Something moves. The recommendation is
Search: it is a tool, not a room, and the app already has `ScreenBar` for putting actions in a
toolbar, plus `KeyCommands` for ⌘F. It stays a room in `EmbrSidebarOutline` — the sidebar keeps
listing every room, which is the invariant `SidebarOutlineTests` protects — and the bar shows five
of them. Signed out, the bar is unchanged (`Top · Favorites · Chats · Search`), because there is no
graph to draw from, and Clips is not offered.

This is the one genuinely contested call in this document. The alternatives are worse:
- **Six tabs** puts Search behind a "More" list, which is the worst possible place for a search box.
- **Clips inside Following** (a segment above the live list) makes a full-screen player live inside a
  navigation stack that also lists channels; every exit, rotation and float fight in the app follows.
- **Clips replaces Top** removes the only room that is not about the viewer's graph.

### 3.2 Structure

The room is a `UIViewController` hosting a pager, not a list of cards. It has three zones:

```
┌─────────────────────────────────────────┐
│ 12 new · since 18:40        ⚙  ⋯        │   ← header (fades with chrome)
├─────────────────────────────────────────┤
│                                         │
│                 CLIP                    │   ← the page: one clip, looped
│                                         │
│  Channel · Game · 0:24            🔊    │   ← info shelf, sits in the letterbox
│  Title of the clip                      │
│  ▓▓▓▓▓░░░░░░░░░ 12s           232k views│   ← scrub line, draggable
├─────────────────────────────────────────┤
│  Fresh          Top          Catch up   │   ← mode, in the bottom safe area
└─────────────────────────────────────────┘
```

- The **header** is the freshness line — the whole point of the room. It says `12 new · since Tue`
  and taps to a sheet listing what is new by channel.
- The **info shelf** lives in the letterbox, not over the picture. For a 16:9 clip on a 19.5:9 phone
  the letterbox is tall enough to hold channel, game, length and title without covering a pixel.
  This is the anti-Twitch-clips-page move: the bars carry information.
- The **mode** is a three-way control, not a hidden menu. It is the bottom 44 points and it fades
  with the chrome, so the picture is never permanently reduced.

### 3.3 Modes

Three modes, each with a different job and a different user sentence:

| Mode | The sentence it answers | Order |
|---|---|---|
| **Fresh** (default) | "What did my follows do since I last looked?" | New shelf, then missed shelf, then your-games shelf |
| **Top** | "What were the good moments this week?" | Top-this-week shelf (views, last 7 days, unseen first), then new, then missed |
| **Catch up** | "I was away for a month. What did I miss?" | Missed shelf, oldest unseen first, dated window of 90 days |

"Oldest" on its own is not a mode. Nobody asked for it, it has no ending, and a channel page already
does it better. "Catch up" is oldest-unseen inside a dated window, which is a different and useful
thing.

A fourth selector, **channel**, is not a mode: tapping the channel name opens that channel's own
feed, which already exists (`ClipFeedViewController`). The room is the aggregate; the channel is the
source.

---

## 4. The tape

The feed is not a query result. It is composed.

### 4.1 Shelves

A shelf is a query with a reason. Three of them:

```
new      clips from followed channels created after the last visit, newest first
missed   unseen clips from followed channels, weighted by how long since that channel appeared
games    clips from the games your follows play, via Get Clips by game_id, unseen only
```

The `missed` shelf is where fairness lives. Sort key:

```
score = unseenWeight × recencyDecay(age) × channelFairness(lastShownAt, followAge)
```

- `channelFairness` rises the longer a channel has been absent from the tape, so a channel with 400
  clips cannot starve one with 6. It is the "small streamers buried" complaint, solved with
  arithmetic instead of a model.
- `recencyDecay` is a 30-day half-life. Clips older than 90 days never enter a shelf.

### 4.2 Interleaving rules

Composition is a deterministic function, not a shuffle, so it can be tested and reasoned about:

```
compose(pool, seen, history, rules) -> [Clip]
```

Rules, applied in order, skipping a clip that breaks one if any alternative remains:

1. Never the same clip twice, ever. `seen` is permanent for clip IDs.
2. No two consecutive clips from the same broadcaster. (TikTok's own published floor.)
3. No more than two of the same game in any window of five.
4. No more than three clips from one broadcaster in any 20.
5. A channel that has not appeared in the last 30 clips gets priority over one that has.
6. If the pool cannot satisfy the rules, relax 3, then 4, then 2 — never 1.

This lives in `EmbrCore` as a pure function over value types, which is why it can be tested on
Linux with no simulator.

### 4.3 The seen store

GRDB, one table, migrated like everything else:

```sql
CREATE TABLE clip_seen (
  clip_id     TEXT PRIMARY KEY,
  first_seen  DOUBLE NOT NULL,     -- when it entered the tape
  watched     DOUBLE NOT NULL,     -- seconds actually played
  completed   BOOLEAN NOT NULL,    -- reached the end or 90% of it
  mode        TEXT NOT NULL
);
CREATE INDEX clip_seen_first_seen ON clip_seen(first_seen);
```

- A clip is written to `clip_seen` when it is *shown for two seconds*, not when it is fetched. This
  is what stops a pull-to-refresh from burning the pool.
- Entries are trimmed to the newest 5,000 per account.
- The store is per Twitch user id, so a sign-out and sign-in does not start over.
- `watched` and `completed` are what make the "you're caught up" card honest and what a future
  ranker would need; nothing today reads them beyond the resume marker.

### 4.4 The end of the tape

```
        You're caught up.
        14 clips from 9 channels you follow.

        [ 42 older clips you haven't seen ]     ← Catch up
        [ Back to the top ]                     ← the tape again
```

This is the single most important screen in the feature, because it is the only one TikTok and
Twitch's Discovery Feed do not have. The research is unambiguous: the bad feeling arrives as boredom
before it arrives as guilt, and every escape hatch the big platforms shipped is a factory reset
because they have nothing better. A follow graph has something better: it ends, and then it offers
the live stream, which is the product.

Being caught up is five different situations, and the room must not show one for another. The
supply state decides which card appears when the tape has nothing to play:

| Supply | Meaning | The room shows |
|---|---|---|
| `noClips` | Nothing ever fetched for these follows | "No clips from the channels you follow yet." + Find channels |
| `filling` | A fill is running and the tape is still empty | Magnifier, "Looking further down your follows…", "N channels left to check" + spinner |
| `channels` | Everything asked for has been seen, channels remain | "You've seen every clip from the channels checked so far." + **Check N more channels**, "M channels not checked yet" |
| `caughtUp` | Every channel covered for this order and every clip seen | "You've seen the last three months of clips." + **Watch these again** |
| `failed` | Every request in the last fill failed, or the follow list could not be read, with nothing left to play | "Couldn't load clips — try again." + Retry |

Only `failed` offers a retry. `channels` is the state that used to be a dead end: a follow list
wider than the four batches one fill covers, presented as if the room were finished. It now says
how many channels are left, and the room fills up to three more times on its own while the tape is
empty before it hands the action back.

The feed's own end card follows the same rule: it offers **Check N more channels** whenever the
follow graph is wider than the sweep, and only says "You're caught up" when every channel has been
asked for this order and every clip has been seen. A check asks four batches (up to 80 channels), so
the button says what it will really do and the note says how many are still unchecked — one check
never silently promises the whole list.

An empty room keeps the tab bar. The bar leaves only while a tape is playing, because the feed's own
close button is the exit then and that button goes away with the feed: a caught-up card over a hidden
tab bar left no way to reach another room without relaunching the app.

### 4.5 Resume

A clip with `watched > 2` and `completed == false` resumes where it stopped when it comes back
around (which is rare, by rule 1) and shows a 1-pixel hairline at that position when it appears in
the "caught up" sheet's list. Cheap, honest, and it is the thing YouTube removed and got yelled at
for.

---

## 5. Data

### 5.1 What Twitch gives us

Verified against the Helix reference (December 2026):

- `GET /helix/clips` takes exactly one of `broadcaster_id` (singular), `game_id` or `id`. There is
  no multi-channel form, no follows-scoped clips endpoint, and no clip EventSub topic.
- `first` is 1–100, default 20. There is no `sort` parameter; results come back by view count.
- `started_at` / `ended_at` filter on the *broadcast* time, which is the only way to window results.
- About 1,000 clips are reachable per query across pages.
- One point per call. The bucket is 800 points/minute.

So "clips from the people I follow" is N calls, one per channel. That fact decides the architecture.

### 5.2 The sweep

Do not query every follow on every open. Query a rolling window:

- A local pool (`clip` in GRDB) holds every fetched clip, so a launch plays from it before a single
  request and a clip already fetched is never downloaded twice. It is pruned at 120 days and 6,000
  rows.
- `clipSweep` remembers both when a channel was last asked and **how far back** that ask reached
  (`sweptSince`), so coverage is per order: a channel asked for Fresh's week is still due for Top's
  month and Catch up's ninety days.
- A fill is up to **four batches of 20 channels that are least covered** for the current order, live
  ones first, five requests at a time, with `first = 60` — 80 points, 10% of the bucket. A channel
  already covered is not asked again for six hours, so a full sweep of 100 follows costs 100 points
  and takes two fills.
- A fill starts when the order has fewer than **12 unseen clips** left and stops as soon as it has
  12 again. When the room is empty it runs up to **three more fills** on its own (320 channels at the
  most), and only continues while every request in the previous fill succeeded. This is what replaced
  the dead end where a large follow list stopped after one sweep and offered "Check again"; a graph
  wider than that, or one flaky request, leaves the honest "Look through N more channels" action
  instead of a spinner that never ends.
- Pull-to-refresh ignores the six-hour interval and asks the 80 longest-waiting channels, because
  asking on purpose is the point of the gesture.
- `game_id` queries (the `games` shelf) are shared across all follows who play that game and are
  cached for 10 minutes.

A cold start with no pool: read the stored follow list and the pool, sweep the 20 least-covered
channels, and open on whatever arrives first rather than waiting for the whole sweep.

The fetch window is one definition, `ClipTapeRules.fetchWindow(for:)`: a week for Fresh, a month for
Top (as wide as its ladder goes), three months for Catch up. Fetching more than the narrowest order
would only download clips that order cannot hold; fetching less is how Top and Catch up used to run
out after a single tape.

### 5.3 Clip → pixels

Twitch clips are signed MP4s resolved through the worker (`/playback/clip/{id}`), which is what
`ClipSourceCache` already does. Two changes for a feed:

- **TTL.** The signed URL expires. `ClipSourceCache` hands a resolved URL out for 30 minutes and
  resolves it again after that, and a player failure resolves the clip again once before the page
  shows its error: a stale link is not a broken clip.
- **Prefetch the resolve, not the file.** Resolving 5 ahead costs one worker call each and makes the
  swipe instant; downloading 5 MP4s on cellular is not worth it.

---

## 6. Playing

The existing stack is already close: three players (previous, current, next), a three-clip lookahead
of resolved sources, posters as preroll, per-page pause. A feed adds four things:

1. **A player pool keyed by clip id, not by cell.** The cell attaches a player it is handed; the page
   owns the pool. Rotation and re-dequeue then never show a poster flash.
2. **`preroll(atRate:)`** on the next item once it is `readyToPlay`, cancelled on any seek. Roughly
   60% of clips then start on the frame the finger lands.
3. **Buffer discipline**: 4 s ahead on the visible item, 2 s on neighbours, 1 s in Low Power Mode,
   and neighbours stop entirely on cellular with Low Data Mode on.
4. **One audio session**, chosen when the room appears and activated **off the main thread**:
   activation is a synchronous trip to the audio server, and a hang report from build 69 measured it
   at 780 ms inside `viewDidAppear` — long enough for the system to sample the run loop. The first
   clip's player activates the session itself if it gets there first. Mute is a room-level setting
   with memory, and it is always on screen — never a speaker that fades out.

Budget: three resident players, hard ceiling five, ~1.5 MB/s network while scrolling, no more than
120 MB of pool. On a 60 s idle pause, drop to the current player only.

---

## 7. Landscape

The feed is the reason landscape becomes a first-class shape on iPhone rather than a video-only
mode. In an 852 × 393 window the page becomes a **horizontal carousel of 16:9 cards** — the same
arrangement the iPad already gets, switched on for any window at least 700 points wide that is wider
than it is tall.

```
  ┌───────────────┐  ┌───────────────────────────┐  ┌───────────────┐
  │   previous    │  │  CLIP · full 414 × 233     │  │     next      │
  └───────────────┘  │  Channel · Game · 0:24     │  └───────────────┘
                     │  ▓▓▓▓▓░░░░░░ 12s           │
                     └───────────────────────────┘
        Fresh              Top             Catch up
```

- The card is `min(width − 96, (height − 160) × 16/9)`, which is 414 × 233 at 852 × 393 — the clip
  is 2.8× the area it occupies in portrait, and the neighbours peek 199 points each side.
- Chrome widens to the window and sits in the top and bottom margins of the stage, never over the
  picture.
- The backdrop is the clip's own blurred frame, dimmed, so the letterbox is part of the image.
- The page pill moves under the card and the mode control moves into the bottom safe area.
- Swiping sideways moves the carousel; swiping down past the first card still dismisses.
- On a foldable's inner display the carousel splits on the crease: the card never straddles it.

Portrait remains a page-height vertical feed. The two are the same controller with two metrics
profiles, which is the shape `ClipFeedMetrics` already has.

---

## 8. What not to build

- **A ranker.** No ML, no per-user model, no "because you watched". The rules in §4.2 plus a seen
  store are more novelty than any of the platforms shipping the problem, and they can be explained
  in one sentence when someone asks why they saw a clip.
- **Vertical crops.** Never crop a 16:9 game to fill a phone. Letterbox, and put information in it.
- **Comments, likes, remixes, a creator programme.** This is a viewer for a follow graph.
- **Autoplay with sound that cannot be turned off for good.** Mute is a setting with memory and a
  permanent control.
- **An infinite tape.** The end card is a feature.

---

## 9. Slices

Each slice is shippable on its own and has a verification.

| Slice | Content | Verified by |
|---|---|---|
| 1 | Sweep + pool + tape composer in EmbrCore, no UI | `swift test --filter ClipTape` — **done**, 12 tests |
| 2 | The room: pager, chrome, modes, end card, seen store | `SHOT_ROUTE=clipsroom` with `SHOT_AUTH=1` and the demo world — **done** |
| 3 | Landscape carousel, fold, rotation without a poster flash | **done** for the carousel; the fold is still untested on a Duo |
| 4 | The freshness header (done), the supply states and caught-up card (done), resume markers | The header and every supply state are built and captured; resume markers are not |
| 5 | The `games` shelf | Not built: the tape is follow-graph only today |

---

## 10. The contract this feature must keep

- No clip from outside the follow graph, ever, except on the `games` shelf, which is still the games
  they follow.
- Nothing about watching or chatting is gated. The Founding Member offer never appears here.
- The seen store never leaves the device.
- The feed works signed out by not existing: `Clips` is not in a signed-out bar.
