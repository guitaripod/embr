# App Store screenshots

Ten panels for the iPhone 6.9" (1320×2868), ten for the iPad 13" (2064×2752) and ten for the iPhone Duo over its
four sizes, in all 24 listing languages, plus the Header (3840×1646) and the Search Results image (3840×2560). Every
panel is the same design: a dark night with ember and violet light drifting across the whole set, a two-line
headline whose second line glows in Embr's ember gradient, a short line under it, and the capture in its real
device frame (`frames`). What a panel is about stands in big letters over the spot where the device shows it, and
what a streamer says in a speech bubble beside their camera.

Everything shown comes from the DEBUG demo world (`EMBR_DEMO=1`): invented channels, procedural stream art and
scripted chat with Twitch, 7TV, BetterTTV and FrankerFaceZ emotes, so every capture is the same each run, works
offline and shows no stranger's message and no real streamer. What the streamers say is written in `DemoSpeech`, and
how it reads in 20 languages in `DemoSpeech+Readings`.

| Panel | Capture | iPhone | iPad | Duo |
|---|---|---|---|---|
| subtitles | a Spanish stream (for Spanish pictures a Japanese one) read in the picture's language | 1 | 1 | 1 book pose |
| readaloud | the streamer reads the viewer's own message aloud | 2 | 2 | 2 laptop pose |
| emotes | the emote keyboard over the Chats room | 3 | 3 | 6 inner upright |
| again | What Was Said over a stream gone back in | 4 | 4 | 3 book pose |
| hearth | Favorites | 5 | 6 | 4 laptop pose |
| styles | the Chats room, every chat in a style of its own | 7 | 5 | 5 book pose |
| unfold | the first capture on the open phone and on the closed one | | | 7 both, outer upright |
| library | the Library room | 8 | 7 | 8 outer upright |
| fullscreen | full screen with chat, on the iPhone in three layouts | 6 | | 9 outer sideways |
| sidebyside | three chats next to each other | | 8 | |
| audio | sound alone | 9 | 9 | |
| supporter | the Founding Member fitting room | 10 | 10 | 10 outer upright |

`scripts/capture-store-panels.py` holds the switches that pose each of them.

## Run

```bash
scripts/ios-build.sh "platform=iOS Simulator,id=<udid>"     # or xcodebuild into a scratch DerivedData
scripts/capture-store-panels.py --sim <iPhone 17 Pro Max> --app <Debug-iphonesimulator/Embr.app>
scripts/capture-store-panels.py --sim <iPad Pro 13"> --app <…/Embr.app> --device ipad
scripts/capture-store-panels.py --sim <iPhone Duo> --app <…/Embr.app> --device duo
scripts/store-panels.py                 # every device and locale into store/shots/<device>/<locale>/
scripts/store-panels.py --creative      # store/creative/[<locale>/]{header-3840x1646,search-3840x2560}.png
scripts/site-pictures.py                # the pictures of midgarcorp.cc/embr, and the one in the app's README
uv run --with pillow python ../../tools/store/phone_loop.py embr take.mov 7.95 8    # its moving phone: a recording, where the loop starts, how long it is
midgar shots embr --train ios --apply   # upload
```

`--languages`, `--shot` (more than once) and `--missing` take part of the captures, `--locale`, `--panel` and
`--out` compose part of the panels. The devices can be captured at the same time, each on its own simulator; a
picture takes about 25 seconds.

- **Captures** land in `marketing/raw/<device>/<language>/<shot>.png` (gitignored), on a Duo with the pose in the name
  (`<shot>__<pose>.png`), and beside each a `.json` with the places of the parts the panels enlarge. The app writes those
  down itself (`SHOT_PLACES=1`), and a picture only counts when they are the same before and after it was taken.
- **The `-large` captures** are the same moments with the app's own text sizes turned up. Only the enlarged parts come from
  them.
- **Six listing languages have no interface in Embr** (Arabic, Indonesian, Russian, Thai, Turkish, Vietnamese) but can be read
  in: the pictures with subtitles are taken in them, with English around the subtitles, and the rest are the English ones.
- **iPad captures are upright** and come from a copy of the build marked `UIRequiresFullScreen`. Choose Full Screen Apps in
  that simulator's Settings › Multitasking & Gestures first, or every picture has the window's resizing corner.
- **iPhone Duo captures** need `duoctl` and the `iphone-duo` skill, whose `capture.py` knows the poses. The App Store takes
  ten pictures per language over all four sizes.
- **The page's pictures** need three English captures of their own (`site-mentions`, `site-chatters`,
  `site-moderation`), which `capture-store-panels.py` takes with the iPhone's others. After either site script run
  `node scripts/generate-screenshot-variants.mjs` and `node scripts/generate-picture-revisions.mjs` in `web/midgarcorp`,
  or its build stops at the first new picture.
- **The App Preview** (`store/previews/ios/IPHONE_67.mp4`, gitignored) is cut from five takes of the demo world by the method
  in `ops/runbooks/screenshots-and-previews.md`. Its takes, taps and cut list stay in `~/Videos/previews/embr/` on the Mac; the
  page's moving phone is one of the same takes. Pin the simulator's status bar with `--batteryState discharging`, or the
  battery is green.
- **A folded iPhone Duo is `frames`' own picture of it** (`iPhone Duo Book Pose`, `iPhone Duo Laptop Pose`), never a flat one
  bent here. Its screen is not a rectangle there, so `store-panels.py` measures once where each pixel of a capture ends up, by
  framing pictures whose colors are coordinates (`fold_map`, kept in `marketing/framed/duo/<pose>.npy`), and stands the
  speech bubble and the large words by that. What belongs above the fold goes in laptop pose, what has two columns in book
  pose: a screen of one column runs across the crease there.
- **Layouts** (`Panel.layout`): `beside` sets the text in a column next to the whole device, on the other side in Arabic;
  `table` stands a laptop on its reflection; `pair` lays the closed Duo over the open one at its true size; `wide` and
  `stack` are for devices held sideways.
- **The Header has no words of its own; the Search Results image has the first panel's.** iOS 27 shows the latter in search in
  place of the screenshots, about 360 points wide, so it says one thing. `tools/store/place_creative.py` puts both on an
  editable version.
- **Look at every panel in every language** at full size before it is uploaded: texts are cut, broken or wrong in one
  language and fine in the next.

## Captions

`marketing/captions.json` has two title lines, the line that glows, and the line under it, per listing locale. Keep a
title line within 20 characters (10 in Chinese and Japanese), never use a word for "free" (guideline 2.3.7) or a
price, and check what a caption claims against the code. The line under a headline is broken into two even lines, in
Chinese and Japanese where a reader pauses; a `|` in it says where, for the words a rule cannot know. A caption that names
the iPhone names the iPad on iPad panels.
