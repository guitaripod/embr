# App Store screenshots

Ten panels for the iPhone 6.9" (1320×2868), ten for the iPad 13" (2064×2752) and ten for the iPhone Duo over its
four sizes, in all 24 listing languages, plus the text-free Header and Search Results image (5244×2950). Every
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
| subtitles | a Spanish stream (for Spanish pictures a Japanese one) read in the picture's language | 1 | 1 | 1 inner sideways, 7 outer upright |
| readaloud | the streamer reads the viewer's own message aloud | 2 | 2 | 2 inner upright, 8 outer upright |
| emotes | the emote keyboard over the Chats room | 3 | 3 | 5 inner upright |
| again | What Was Said over a stream gone back in, on a Duo in book pose | 4 | 4 | 3 inner sideways |
| hearth | Favorites | 5 | 6 | 6 inner upright |
| fullscreen | full screen with chat, on the iPhone in three layouts | 6 | | 10 outer sideways |
| chats, sidebyside | the Chats room | 7 | 5 | 4 inner sideways |
| audio | sound alone | 8 | 9 | |
| usercard | a chatter's card, as a moderator sees it | 9 | 7 | |
| mentions | who mentioned the viewer, over the Chats room | | 8 | |
| supporter | the Founding Member fitting room | 10 | 10 | 9 outer upright |

`scripts/capture-store-panels.py` holds the switches that pose each of them.

## Run

```bash
scripts/ios-build.sh "platform=iOS Simulator,id=<udid>"     # or xcodebuild into a scratch DerivedData
scripts/capture-store-panels.py --sim <iPhone 17 Pro Max> --app <Debug-iphonesimulator/Embr.app>
scripts/capture-store-panels.py --sim <iPad Pro 13"> --app <…/Embr.app> --device ipad
scripts/capture-store-panels.py --sim <iPhone Duo> --app <…/Embr.app> --device duo
scripts/store-panels.py                 # every device and locale into store/shots/<device>/<locale>/
scripts/store-panels.py --creative      # store/creative/<locale>/header.png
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
- **Look at every panel in every language** at full size before it is uploaded: texts are cut, broken or wrong in one
  language and fine in the next.

## Captions

`marketing/captions.json` has two title lines, the line that glows, and the line under it, per listing locale. Keep a
title line within 20 characters (10 in Chinese and Japanese), never use a word for "free" (guideline 2.3.7) or a
price, and check what a caption claims against the code. The line under a headline is broken into two even lines, in
Chinese and Japanese where a reader pauses; a `|` in it says where, for the words a rule cannot know. A caption that names
the iPhone names the iPad on iPad panels.
