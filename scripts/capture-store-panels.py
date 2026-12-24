#!/opt/homebrew/bin/python3
"""Capture the raw screens behind Embr's App Store panels, in every app language, from the demo world.

`EMBR_DEMO` runs the DEBUG build against an invented, offline Twitch: fictional channels, procedural
stream art and scripted chat, so every capture is the same each run, safe to publish and free of
strangers' messages. Each screen is posed by the `SHOT_` switches `App/ScreenshotRouter.swift` reads, so
nothing is tapped. The simulator is launched once per screen in the target language and photographed once
the screen has had its time and shows the subtitle, the news or the message a shot is about. The app itself
writes down where those are twice a second (`SHOT_PLACES=1`), and a picture counts only when it says the same
before and after it was taken, so none catches a subtitle that is changing. Beside the list of what was said the
stream goes on, so there the picture is taken of a line that has just come. A message that is read aloud first
gets the seconds its light takes to run over it. A picture of the wrong size and a blank one are taken again, five times at
most. A screen that failed them all is named at the end, and the run goes on with the others.

Subtitles are written in the language of the picture. The streamer speaks Spanish, and Japanese for the
Spanish pictures, so the words on screen are always a translation; in full screen it is English, as spoken in the
English pictures and translated in every other. Six listing languages have no interface of
their own in Embr but can be read in, so for those only the pictures with subtitles are taken, in English around
them. The `-large` shots are the same moments with the app's own text sizes turned up, only for the parts a panel
lays over the phone in big letters.

iPad captures are portrait. An app that turns its own window to landscape lands in iPadOS's windowed
mode on the simulator, wallpaper and Dock around it, so the iPad runs a copy of the build marked
UIRequiresFullScreen and stays upright. Choose Full Screen Apps in the simulator's Settings › Multitasking &
Gestures first: in Windowed Apps every picture carries the window's resizing corner.

An iPhone Duo is folded and turned through `duoctl`, with what the iphone-duo skill's capture.py knows of its
poses, and each pose is photographed in every language before the next, since changing it is the slow part.

Output: marketing/raw/<device>/<language>/<shot>.png, opaque RGB, and beside it <shot>.json with the
places of the parts scripts/store-panels.py lifts out of the picture, in its pixels. On a Duo both are named
<shot>__<pose>.

Usage:
  scripts/capture-store-panels.py --sim <udid> --app <Debug-iphonesimulator/Embr.app>
      [--device iphone|ipad|duo] [--languages en,de] [--shot subtitles] [--out DIR] [--missing]
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT.parent.parent / "tools" / "store"))
from duo_raws import load_capture

RAW = ROOT / "marketing" / "raw"
BUNDLE = "com.guitaripod.embr"
LANGUAGES = {"en": "en_US", "de": "de_DE", "es": "es_ES", "fr": "fr_FR", "it": "it_IT", "ja": "ja_JP", "ko": "ko_KR",
             "pl": "pl_PL", "pt-BR": "pt_BR", "zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "sv": "sv_SE", "da": "da_DK",
             "nb": "nb_NO", "fi": "fi_FI"}
READ_ONLY = ("ar", "id", "ru", "th", "tr", "vi")
IN_READ_ONLY = ("subtitles", "subtitles-large", "again", "fullscreen-glass", "fullscreen-page", "fullscreen-band")
COMMON = {"EMBR_DEMO": "1", "SHOT_THEME": "dark", "SHOT_AUTH": "1", "SHOT_PLACES": "1"}
STATUS_BAR = ["--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
              "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "discharging", "--batteryLevel", "100",
              "--operatorName", ""]
READ = ("subtitle", "news", "message")
LIGHT_RUNS = 13
LINE_FADES = 0.5
SCALE = {"iphone": 3, "ipad": 2, "duo": 3}
DUO_POSES = {"book-landscape": ("subtitles", "subtitles-large", "again", "styles"),
             "laptop-portrait": ("readaloud", "readaloud-large", "hearth"),
             "inner-portrait": ("emotes",),
             "outer-portrait": ("subtitles", "library", "supporter"),
             "outer-landscape": ("fullscreen-glass",)}
SIZES = {"iphone": {(1320, 2868), (2868, 1320)}, "ipad": {(2064, 2752)}}


@dataclass
class Shot:
    """One screen: the switches that pose it, the seconds it gets, the parts that must be on it, the seconds they get once
    they are, whether iOS's own text size is turned up for it, whether the parts have to hold still, which a stream that
    goes on under its list of lines does not do, whether only the site shows it, which is in English, and what is said
    to the app at launch besides the switches."""

    name: str
    switches: dict
    seconds: float
    shows: tuple = ()
    devices: tuple = ("iphone", "ipad")
    settles: float = 2
    large: bool = False
    still: bool = True
    site: bool = False
    arguments: tuple = ()


def foreign_stream(language):
    """A stream in a language the picture's reader does not read, the line held for the picture of a subtitle, and the
    language it is read in."""
    channel, line = ("kitsunetea", "7") if language == "es" else ("paperlantern", "5")
    return {"SHOT_ROUTE": "channel", "SHOT_CHANNEL": channel, "SHOT_SUBTITLES": language}, line


def shots(language):
    foreign, line = foreign_stream(language)
    subtitled = {**foreign, "SHOT_SUBTITLELINE": line}
    read = {"SHOT_ROUTE": "channel", "SHOT_CHANNEL": "lumenfox", "SHOT_ANSWERS": "1", "SHOT_CHATAS": "emberfan",
            "SHOT_SUBTITLES": "spoken", "SHOT_SUBTITLELINE": "2", "SHOT_EVENTSAFTER": "600"}
    full = {"SHOT_ROUTE": "channelfullchat", "SHOT_CHANNEL": "lumenfox", "SHOT_SUBTITLES": "spoken" if language == "en" else language,
            "SHOT_SUBTITLELINE": "8", "SHOT_EVENTSAFTER": "600"}
    return [
        Shot("subtitles", subtitled, 4, shows=("subtitle",)),
        Shot("subtitles-large", {**subtitled, "SHOT_SUBTITLESIZE": "2"}, 4, shows=("subtitle",)),
        Shot("readaloud", read, 10, shows=READ, settles=LIGHT_RUNS),
        Shot("readaloud-large", {**read, "SHOT_CHATSIZE": "8"}, 10, shows=READ, settles=LIGHT_RUNS, large=True),
        Shot("again", {**foreign, "SHOT_SAIDLIST": "5", "SHOT_SAIDSINCE": "90", "SHOT_REWIND": "40", "SHOT_REWINDAT": "8",
                       "SHOT_CONTROLS": "1"}, 12, shows=("subtitle",), still=False),
        Shot("emotes", {"SHOT_ROUTE": "chats", "SHOT_SHEET": "emotes"}, 12),
        Shot("hearth", {"SHOT_ROUTE": "favorites"}, 8),
        Shot("fullscreen-glass", {**full, "SHOT_FULLSCREENCHAT": "glass"}, 7, shows=("subtitle",), devices=("iphone",)),
        Shot("fullscreen-page", {**full, "SHOT_FULLSCREENCHAT": "page"}, 7, shows=("subtitle",), devices=("iphone",)),
        Shot("fullscreen-band", {**full, "SHOT_FULLSCREENCHAT": "band"}, 7, shows=("subtitle",), devices=("iphone",)),
        Shot("chats", {"SHOT_ROUTE": "chats"}, 12),
        Shot("styles", {"SHOT_ROUTE": "chats", "SHOT_MEMBER": "1", "SHOT_CHATSTYLES": "sakura,synthwave,forest"}, 12),
        Shot("library", {"SHOT_ROUTE": "library"}, 9),
        Shot("mentions", {"SHOT_ROUTE": "chats", "SHOT_SHEET": "mentions"}, 13, devices=("ipad",)),
        Shot("audio", {"SHOT_ROUTE": "channelaudio", "SHOT_CHANNEL": "quietmoth"}, 9),
        Shot("usercard", {"SHOT_ROUTE": "usercard", "SHOT_CHANNEL": "lumenfox", "SHOT_MODERATOR": "1", "SHOT_EVENTSAFTER": "600"}, 10),
        Shot("supporter", {"SHOT_ROUTE": "supporter"}, 7),
        Shot("site-mentions", {"SHOT_ROUTE": "chats", "SHOT_SHEET": "mentions"}, 13, devices=("iphone",), site=True),
        Shot("site-chatters", {"SHOT_ROUTE": "chatters", "SHOT_CHANNEL": "lumenfox", "SHOT_EVENTSAFTER": "600"}, 12,
             devices=("iphone",), site=True),
        Shot("site-moderation", {"SHOT_ROUTE": "modqueue", "SHOT_CHANNEL": "lumenfox", "SHOT_EVENTSAFTER": "600"}, 12,
             devices=("iphone",), site=True, arguments=("-screenshotModerator", "1")),
    ]


def simctl(*arguments, check=True, timeout=120, environment=None):
    child = {f"SIMCTL_CHILD_{key}": value for key, value in (environment or {}).items()}
    return subprocess.run(["xcrun", "simctl", *arguments], capture_output=True, text=True, check=check, timeout=timeout,
                          env={**os.environ, **child})


def full_screen_copy(app, scratch):
    """A copy of the build marked UIRequiresFullScreen, the only kind of iPad app that may turn its own window."""
    copy = Path(scratch) / "Embr.app"
    shutil.copytree(app, copy, symlinks=True)
    subprocess.run(["/usr/libexec/PlistBuddy", "-c", "Add :UIRequiresFullScreen bool true", str(copy / "Info.plist")],
                   check=True, capture_output=True)
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(copy)], check=True, capture_output=True)
    return copy


def blank(image):
    """True for a capture that is one colour, the simulator's answer while a scene is not drawn yet."""
    pixels = np.asarray(image.convert("L").resize((200, 400)), dtype=np.float32)
    return float(pixels.std()) < 6


def notes_of(sim):
    """The file the app writes down in what is on screen."""
    return Path(simctl("get_app_container", sim, BUNDLE, "data").stdout.strip()) / "Library" / "Logs" / "places.json"


def seen(notes):
    """What the app says is on screen from this moment on: the words and the frame in points of every part."""
    now, until = time.time(), time.monotonic() + 15
    while time.monotonic() < until:
        try:
            page = json.loads(notes.read_text())
            if page["at"] > now:
                return page["parts"]
        except (OSError, ValueError):
            pass
        time.sleep(0.1)
    return {}


def camera(sim, device):
    """What takes a picture of the simulator, a Duo's of the display that is in use."""
    command = ["duoctl", "-d", sim, "screenshot"] if device == "duo" else ["xcrun", "simctl", "io", sim, "screenshot"]

    def take():
        with tempfile.TemporaryDirectory() as scratch:
            path = Path(scratch) / "shot.png"
            subprocess.run([*command, str(path)], check=True, capture_output=True, timeout=120)
            return Image.open(path).convert("RGB")

    return take


def at_rest(notes, shot, until):
    """What is on screen once it holds still, or none when it was changing: the same twice in half a second, or, while the
    stream goes on, a line that has just taken the place of the one before and has faded in."""
    first, then = seen(notes), seen(notes)
    if shot.still:
        return then if then == first else {}
    while then == first and time.monotonic() < until:
        then = seen(notes)
    time.sleep(LINE_FADES)
    return then


def catch(take, notes, shot):
    """A picture with everything on it the shot is about, the same before it was taken and after it, and where that is."""
    if not shot.shows:
        return take(), {}
    until = time.monotonic() + 45
    while not set(shot.shows) <= set(seen(notes)):
        if time.monotonic() > until:
            return None, {}
    time.sleep(shot.settles)
    while time.monotonic() < until:
        before = at_rest(notes, shot, until)
        if not set(shot.shows) <= set(before):
            continue
        image, after = take(), seen(notes)
        if after == before:
            return image, before
    return None, {}


@dataclass
class Pose:
    """How the device is held: its name on a Duo, the shots it is held so for and the sizes its pictures have."""

    name: str
    shots: "tuple | None"
    sizes: set


def poses(device, shot_names):
    """The ways the device is held for the pictures that are wanted, a Duo's in the order they follow best."""
    if device != "duo":
        return [Pose("", None, SIZES[device])]
    slots = load_capture().SLOT_SIZES
    states = {name: slot for name, _, _, slot in load_capture().STATES}
    held = [Pose(name, names, {size for size, slot in slots.items() if slot == states[name]}) for name, names in DUO_POSES.items()]
    return [pose for pose in held if not shot_names or set(pose.shots) & set(shot_names)]


def turn(duo, pose):
    """Folds and turns the Duo, with a screen in front that is laid out in every pose."""
    hinge, orientation = next((hinge, orientation) for name, hinge, orientation, _ in load_capture().STATES if name == pose.name)
    duo.launch(*duo.neutral)
    time.sleep(6)
    turned, note = duo.set_pose(hinge, orientation, pose.name)
    if not turned:
        sys.exit(f"the Duo did not take {pose.name}: {note}")


def shoot(sim, device, language, shot, pose, path, notes):
    """Takes one picture and says whether there is one."""
    interface, problem = "en" if language in READ_ONLY else language, ""
    for _ in range(5):
        simctl("terminate", sim, BUNDLE, check=False)
        time.sleep(1)
        notes.unlink(missing_ok=True)
        sizes = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] if shot.large else []
        simctl("launch", sim, BUNDLE, "-AppleLanguages", f"({interface})", "-AppleLocale", LANGUAGES[interface], *sizes,
               *shot.arguments, environment={**COMMON, **shot.switches})
        time.sleep(shot.seconds)
        image, parts = catch(camera(sim, device), notes, shot)
        if image is None:
            problem = f"{' and '.join(shot.shows)} never stood still"
        elif image.size not in pose.sizes:
            problem = f"it came out at {image.size}"
        elif blank(image):
            problem = "it is blank"
        else:
            image.save(path)
            places = {name: [round(value * SCALE[device]) for value in part["frame"]] for name, part in parts.items()}
            path.with_suffix(".json").write_text(json.dumps(places))
            return True
        print(f"  retaking {language}/{shot.name}: {problem}", flush=True)
    return False


def pictures(args, language, pose):
    """The shots a language wants of a pose, each with the file it goes to."""
    for shot in shots(language):
        path = args.out / args.device / language / f"{shot.name}{'__' + pose.name if pose.name else ''}.png"
        skipped = shot.name not in pose.shots if pose.shots else args.device not in shot.devices
        skipped = skipped or (args.shot and shot.name not in args.shot)
        skipped = skipped or (shot.site and language != "en")
        skipped = skipped or (language in READ_ONLY and shot.name not in IN_READ_ONLY)
        if not skipped and not (args.missing and path.exists()):
            yield shot, path


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--sim", required=True)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--device", choices=["iphone", "ipad", "duo"], default="iphone")
    parser.add_argument("--languages", default=",".join([*LANGUAGES, *READ_ONLY]))
    parser.add_argument("--shot", action="append")
    parser.add_argument("--out", type=Path, default=RAW)
    parser.add_argument("--missing", action="store_true", help="take only what is not there yet")
    args = parser.parse_args()
    simctl("boot", args.sim, check=False)
    simctl("bootstatus", args.sim, "-b", timeout=600)
    simctl("status_bar", args.sim, "override", *STATUS_BAR)
    with tempfile.TemporaryDirectory() as scratch:
        app = full_screen_copy(args.app, scratch) if args.device == "ipad" else args.app
        simctl("install", args.sim, str(app))
        notes = notes_of(args.sim)
        failed, duo = [], load_capture().Duo(args.sim, BUNDLE, 3) if args.device == "duo" else None
        if duo:
            duo.neutral = ({**COMMON, "SHOT_ROUTE": "chats"}, [])
        for pose in poses(args.device, args.shot):
            wanted = [(language, shot, path) for language in args.languages.split(",")
                      for shot, path in pictures(args, language, pose)]
            if duo and wanted:
                turn(duo, pose)
            for number, (language, shot, path) in enumerate(wanted):
                path.parent.mkdir(parents=True, exist_ok=True)
                if not shoot(args.sim, args.device, language, shot, pose, path, notes):
                    failed.append(f"{language}/{path.stem}")
                if number + 1 == len(wanted) or wanted[number + 1][0] != language:
                    print(" ".join(filter(None, (args.device, pose.name, language))) + ": done", flush=True)
    simctl("terminate", args.sim, BUNDLE, check=False)
    if failed:
        sys.exit(f"capture failed: {args.device}: {', '.join(failed)}")


if __name__ == "__main__":
    main()
