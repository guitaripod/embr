# The evidence behind the Clips feed

Compiled 2026-12-09 for `docs/clips-feed.md`. Every claim there that is not about Embr's own code
comes from here.

How it was gathered: 2,000 most recent US App Store reviews (500 each of TikTok, Twitch, YouTube,
Instagram), 1,045 Reddit posts and comments harvested through the Arctic Shift and PullPush archives
(575 scored 2 or more), ten full comment trees, platform announcements from Twitch, TikTok, Instagram
and YouTube, six academic papers, and Digiday's Twitch reporting.

What it cannot tell you: the Reddit corpus is threads chosen by topic, so percentages inside it
measure how often a theme appears in conversations about feeds, not how many people hold the view.
The App Store sample over-weights whatever is being review-bombed that week. The report leans on
where the two agree. X and Bluesky refuse unauthenticated reads from here, so anything sourced from
X is second-hand and marked. There is no public usage data on how often anyone opens a Following tab
in any app; every claim about that is inference from what people say, not measurement.

---

## 1. What people complain about, ranked

| Theme | Share of Reddit corpus | Share of store reviews |
|---|---|---|
| Repetition and sameness | 10% | — |
| Irrelevance and mistargeting | 6% | — |
| Loss of control over the feed | 6% | — |
| Ads | 8% | 30% |
| Following view displaced | 1% | — |
| Format and audio defects | 3% | pervasive in Twitch's |

Ads are the loudest thing in store reviews and the *quietest* in Reddit threads about ranking: 30.1%
of the 2,000 reviews mention ads, and only 6.4% discuss the feed at all. A clips feed competes with
TikTok's ad load, not with TikTok's algorithm.

### Repetition

> "u like one video about a certain topic now your whole feed is filled with the same thing in
> different ways"
> — TikTok review, 1★, 2026-12-06 · `apps.apple.com/us/review?id=14880733307`

> "mine is all trump, jesus, fourth of july, 30 ads in a row, same 3 news clips. it is driving me
> crazy!"
> — r/TikTok, 2025-07-18 · `reddit.com/r/TikTok/comments/1m2ofcl/tiktok_not_working/n3qq484/`

> "I only see a few memes recycled endlessly."
> — r/TikTok, 2025-03-17 · `reddit.com/r/TikTok/comments/1jdgsyp/tiktok_isnt_what_it_used_to_be/`

"Same" is three complaints: the same topic after one signal, the same clip literally repeating, and
the same *format* ("slop"). The third is not solved by de-duplicating clip IDs.

### Loss of control

> "even when i mute words and block accounts i don't want it still gives me what I'm not interested
> and even gives me the accounts i blocked anyways this app is weird and controlling"
> — TikTok review, 1★, 2026-12-05 · `apps.apple.com/us/review?id=14877777739`

An ICWSM 2026 study that drove researcher-controlled TikTok accounts found "Not Interested" is
"unintuitively buried in the interface", and that "once accounts cease to indicate disinterest in a
topic, many find their feeds dominated by such content again"
(`doi.org/10.1609/icwsm.v20i1.42688`). The qualitative companion (CHI 2025,
`doi.org/10.1145/3706598.3713666`) describes "algorithmic persistence" from the user's side.

---

## 2. Following: tab, sort, or filter

Every platform has shipped all three, and none made Following the default — a fact about platforms,
not users, and the gap a follow-graph client can take.

- **Instagram, March 2022**: Following (chronological) and Favorites (up to 50 accounts) as feed
  views under the word "Instagram", explicitly not defaultable, because its research says people are
  "more satisfied" with a ranked feed
  (`techcrunch.com/2022/03/23/instagram-launches-chronological-and-favorites-feeds-for-all-users-but-they-cant-be-the-default/`).
  The same piece records Twitter shipping a chronological default and scrapping it days later.
- **TikTok, March 2023**: Refresh resets For You and, in the company's words, "your Following feed,
  profile and inbox won't be affected"
  (`techcrunch.com/2023/03/16/tiktoks-new-feature-lets-you-refresh-your-for-you-feed-and-retrain-your-algorithm/`).
  Following is the stable substrate; the algorithmic feed is the mutable experiment.
- **Instagram, November 2024**: a reset for recommendations, with Mosseri warning it will make the
  app "much less interesting at first… if you do end up in a place where you really don't feel good
  about your experience, this gives you an out"
  (`techcrunch.com/2024/11/19/instagram-will-soon-let-you-reset-your-recommendation-algorithm/`).
- **YouTube, November 2026**: the redesign removed the five-button bar and with it the Subscriptions
  tab. "It's the only tab I use in the app" — 386 points on r/youtube
  (`9to5google.com/2026/11/05/youtube-app-redesign-subscriptions-tab/`,
  `reddit.com/r/youtube/comments/1xoah16/`). A comment in the same thread notes that the *filters*
  inside the subscription feed went too: tab, sort and filter are three different wants.
- **Twitch, October 2026**: Stream Recaps sit "right at the top of their feed" and "are built for
  their followers" (`blog.twitch.tv/en/2026/10/20/stream-recaps/`). A month later Twitch published
  "views in the Clips feed have doubled, and Follows from the feed have increased by more than a
  third" (`blog.twitch.tv/en/2026/11/13/twitchcon-san-diego-2026/`), while its CPO told Digiday "We're
  not trying to be TwitchTok"
  (`digiday.com/media/were-not-trying-to-be-twitchtok-twitch-adds-new-short-form-video-feature/`).

**Following is a repair tool, not a destination.** People describe it as the place they go to see
friends and small accounts the algorithm buried, to retrain the algorithm, or to catch a
time-sensitive event:

> "if your fyp starts getting derailed with low-quality, irrelevant crap, just switch to the
> Following tab for a while and engage with the videos you actually enjoy"
> — r/TikTok · `reddit.com/r/TikTok/comments/1seax7m/tiktok_is_unusable_now/`

---

## 3. Repeats and seen state

> "They keep suggesting videos I've already seen and they keep hiding the little red bar that lets me
> know I've already seen that video. In a long series, especially a podcast, this becomes
> increasingly [frustrating]"
> — YouTube review, 1★, 2026-12-05 · `apps.apple.com/us/review?id=14877793697`

People ask to be *told* what they have watched as much as to be spared it. The angriest repetition
review is about a removed affordance, not about a repeat.

> "my fyp was showing the same videos i had already liked no matter how many times i refreshed it"
> — r/TikTok, 2026-01 · `reddit.com/r/TikTok/comments/1qmrcqe/dont_update/`

Pull-to-refresh that re-serves seen content teaches the user that the pool is small. TikTok's own
published rule — viewers "usually won't be served two videos in a row made by the same creator or
that use the same sound" — is a floor, not a ceiling.

---

## 4. Chronological yes, oldest-first no

Zero of the 575 harvested Reddit items ask for clips sorted oldest-first. A real null result.

What people ask for instead:

- **"New since I last looked."** "now I see posts from 3 days ago along with ads, & people I don't
  follow" (Instagram review, 1★); "Also keeps pushing videos from February or early March" (r/TikTok,
  20 points); "Instead of my subs in chronological order, it's now a random mess… I just want to see
  my subscriptions again" (YouTube review, 1★).
- **"Catch up on what I missed."** The whole premise of Stream Recaps. "most of my favorite streamers
  generally streamed when I was asleep due to timezone. I was stuck watching the VODs" (r/Twitch, 92
  points, `reddit.com/r/Twitch/comments/i9cw4b/`).
- **"Show the small streamers being buried"** — a viewer-count sort, not a time sort
  (`reddit.com/r/Twitch/comments/927bhh/`).
- **Archive**, which is a creator want, not a viewer want
  (`reddit.com/r/Twitch/comments/1ycfp8f/`).

Chronological is asked for by people who follow many small channels, people in the wrong timezone,
people watching a live event unfold, and people who suspect the algorithm is hiding a channel they
deliberately followed. That is not a fringe group in a Twitch client; it is the core audience.

---

## 5. Fresh versus endless

**Fatigue is driven by repetition, not by time spent.**

> "Session duration did not predict exhaustion (p = .23), whereas exposure to repetitive content and
> videos from the same author strongly predicted fatigue (F = 63.4, p < .001, R = .46). These findings
> suggest that user fatigue stems less from screen time and more from algorithmic homogeneity that
> limits novelty."
> — *Communications in Humanities Research*, 2025, n=152 · `doi.org/10.54254/2753-7064/2025.ns29205`

A 2026 study (n=425) agrees and ranks the lever:

> "Perceived recommendation novelty is negatively associated with perceived information overload…
> cIPMA identifies perceived recommendation novelty as having the largest absolute total association
> with information fatigue."
> — *Scientific Reports*, 2026 · `doi.org/10.1038/s41598-026-72901-4`

**Interest itself moves on a two-day cycle**, so personalisation state older than about two days is
partly stale by construction: "user interests in short-videos exhibit significant periodicity (with a
2-day short cycle nested within a 12-day long cycle)" (*Analysis of User Interest Shift in Short-Video
Platforms*, 2025 · `doi.org/10.1145/3772726.3772735`).

**The "I should stop" feeling arrives as boredom before it arrives as guilt.** "It's just
disappointing and boring now. I used to scroll for hours, now after a few minutes I'm done." (16
points); "I finally had to leave… was soul crushing"; "too addictive for my ADHD brain so I guess it
was for the best, but I do feel cut off from the world now" (168 points). Both TikTok and Instagram
shipped a factory reset for their recommendation state; a follow graph does not need one, because new
follows are the reset.

---

## 6. Sound and captions

The famous "85% of video is watched without sound" is Digiday, 2016, describing Facebook's
muted-autoplay feed (`digiday.com/media/silent-world-facebook-video/`). It measures a design choice,
not a preference, and a muted Twitch clip is usually a stranger's face with no context. Twitch users
treat audio loss as a one-star bug: "videos just go mute randomly when using mini player? I never
write reviews but this app has me mad!"

There is good evidence captions aid comprehension and accessibility
(`doi.org/10.1145/3613904.3642839`) and essentially none that Twitch clip viewers ask for them: three
of 2,000 reviews mention captions and none ask for them in a feed.

---

## 7. Twitch clips specifically

> "Twitch currently doesn't offer a convenient way to explore clips. Users have to hunt across
> channels, categories, or Reddit to find interesting moments… Clips are scattered and hard to
> browse. When streamers are offline, there's not much to do."
> — r/Twitch, the builder of a third-party TikTok-style clips feed, July 2026
> `reddit.com/r/Twitch/comments/1m8kajk/`

Practitioners doubt Twitch is the place: "People don't go to Twitch to find clips or videos. They go
to YouTube or TikTok" (Vio) and "They need to let the Clips thing go" (Frogan), both via Digiday,
2026-11-13. That is both the argument for this feature and its warning: inside a Twitch client it has
to win on the one axis Twitch owns — these are clips from people I already chose.

The format mismatch is admitted: "We recognize one of the biggest impediments to a really good feed
experience is that most of our video is horizontal 16:9" (Mike Minton, Digiday, 2025-05-13), and the
audience says it back about the new clips page:

> "when viewing a list of clips it's showing them with vertical thumbnails for some reason despite
> pretty much all games having a horizontal aspect, and it no longer displays information like clip
> length, views, or even who took it anymore. Viewing the clip itself also just has a ton of wasted
> space around the clip and does that annoying thing where if you scroll it loads something else as
> if you're watching YouTube Shorts… I loathe this new design"
> — r/Twitch, December 2026 · `reddit.com/r/Twitch/comments/1yfluic/`

Three separate injuries: vertical crops of horizontal games, metadata stripped, and scroll hijacking
the clip being watched. All three are what a designer adds to make clips "feel like short-form".

People are not anti-feed on Twitch — they asked for one for years ("Finally a clips feed!! People
have been asking for this for years!!", 17 points). What they reject is being fed strangers. And they
police the boundary: "This isn't TikTok. We watch streams for hours at a time."

---

## 8. Six design implications that cut against the obvious

1. **Make Following the feed's default and put "since you were last here" at the top.** The obvious
   move is For You with a Following tab. Twitch shipped the opposite and the loudest 2026 user revolt
   in this dataset is YouTube hiding Subscriptions.
2. **Instrument and cap novelty, not watch time.** Both studies find novelty is the largest lever. A
   seen bit plus hard caps beats a better ranker.
3. **Treat 16:9 as a first-class feed format.** Never crop a game to vertical. If you letterbox, make
   the letterbox carry the channel, the game, the length and the clipper.
4. **Solve "already seen" visibly.** A watched indicator and a resume marker convert an endless feed
   into a finite, trustworthy one.
5. **Sound on by default, a permanent mute with memory, captions when muted.** Never mute-first.
6. **Let the feed end, and make the end point at a stream.** Boredom-then-guilt is the failure shape;
   a finished tape that offers the live channel is the exit none of the platforms have.
